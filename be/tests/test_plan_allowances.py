from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock

import pytest
from test_business_plans import AUTH, PRO, URL, WEBHOOK, approved, venue  # noqa: F401

from app.advertising.models import AdvertisingCampaign, BusinessAllowanceUse, BusinessPlanPurchase
from app.advertising.services import plan_allowances
from app.bars_and_restaurants.models.relational_models import Bar
from app.bars_and_restaurants.services import places_service
from app.bars_and_restaurants.services.menu_extraction import MenuExtractionUnavailable, menu_extraction_service
from app.database import database

CAMPAIGNS = "/advertising/campaigns"
POINT = {"latitude": -19.92, "longitude": -43.94}


async def buy_pro(client, headers, dpe):
    await client.post(URL + "/checkout", headers=headers, json=PRO)
    assert (await client.post(WEBHOOK, json=approved(dpe, "900"), headers=AUTH)).status_code == 200


def campaign(**changes):
    return {
        "name": "Chopp",
        "campaign_type": "featured",
        "budget_type": "fixed",
        "budget_amount": 500,
        "start_time": datetime.now(timezone.utc).isoformat(),
        "targeting": {"radius_km": 35},
        **changes,
    }


async def allowances(client, headers):
    return (await client.get(URL, headers=headers)).json()["allowances"]


def nearby(monkeypatch, bar_id, meters):
    monkeypatch.setattr(
        places_service,
        "find_bars_near_location",
        AsyncMock(
            return_value=[
                {"bar_id": bar_id, "approximateLocation": meters, "latitude": -19.9, "longitude": -43.9}
            ]
        ),
    )


@pytest.mark.asyncio
async def test_scans_count_only_successes_and_reset_each_month(venue, monkeypatch):
    client, headers, bar_id, dpe = venue
    await database.execute("UPDATE bar_staff SET accepted_at=CURRENT_TIMESTAMP WHERE bar_id=:bar", {"bar": bar_id})
    extract = AsyncMock(side_effect=MenuExtractionUnavailable("down"))
    monkeypatch.setattr(menu_extraction_service, "extract_menu_from_url", extract)
    body = {"bar_id": bar_id, "menu_url": "https://example.com/menu"}
    assert (await client.post("/menus/extract-url", json=body, headers=headers)).status_code == 503
    assert (await allowances(client, headers))["used"]["scan"] == 0
    extract.side_effect = None
    extract.return_value = {"categories": [], "confidence": 0.9, "raw_text": "", "currency_detected": "BRL"}
    codes = [(await client.post(path, json=body, headers=headers)).status_code for path in ("/menus/extract-url", "/menus/extract")]
    assert codes == [200, 200]
    calls = extract.await_count
    blocked = await client.post("/menus/extract", json=body, headers=headers)
    assert blocked.status_code == 409 and "PLAN_LIMIT_REACHED" in blocked.text
    assert extract.await_count == calls
    await buy_pro(client, headers, dpe)
    assert (await allowances(client, headers))["limits"]["pro"]["scan"] == 10
    assert (await client.post("/menus/extract", json=body, headers=headers)).status_code == 200
    await database.execute(
        BusinessPlanPurchase.__table__.update().values(ends_at=datetime.now(timezone.utc) - timedelta(seconds=1))
    )
    assert (await client.post("/menus/extract", json=body, headers=headers)).status_code == 409
    await database.execute(
        BusinessAllowanceUse.__table__.update().values(created_at=datetime.now(timezone.utc) - timedelta(days=32))
    )
    assert (await client.post("/menus/extract", json=body, headers=headers)).status_code == 200
    monkeypatch.setenv("MERCADOPAGO_PLANS_ENABLED", "false")
    for _ in range(3):
        assert (await client.post("/menus/extract", json=body, headers=headers)).status_code == 200


@pytest.mark.asyncio
async def test_included_campaigns_are_bounded_and_counted_on_publish(venue):
    client, headers, bar_id, dpe = venue
    assert (await client.post(CAMPAIGNS, json=campaign(), headers=headers)).status_code == 403
    await buy_pro(client, headers, dpe)
    far = campaign(targeting={"radius_km": 36})
    long = campaign(end_time=(datetime.now(timezone.utc) + timedelta(days=8)).isoformat())
    unseen = [campaign(campaign_type=kind) for kind in ("banner", "search", "promo_boost", "push_notification")]
    mixed = campaign(placement_distribution={"featured": 60, "search": 40})
    for payload in (far, long, mixed, *unseen):
        assert (await client.post(CAMPAIGNS, json=payload, headers=headers)).status_code == 400
    ids = []
    for kind in ("featured", "map", "featured"):
        response = await client.post(CAMPAIGNS, json=campaign(campaign_type=kind), headers=headers)
        assert response.status_code == 201, response.text
        body = response.json()
        assert body["included_in_pro"] and float(body["budget_amount"]) == 0
        ids.append(body["id"])
    assert (await allowances(client, headers))["used"]["campaign"] == 0
    update = await client.put(f"{CAMPAIGNS}/{ids[0]}", json={"targeting": {"radius_km": 50}}, headers=headers)
    assert update.status_code == 400
    moved = {"placement_distribution": {"search": 100}}
    assert (await client.put(f"{CAMPAIGNS}/{ids[0]}", json=moved, headers=headers)).status_code == 400
    codes = [(await client.post(f"{CAMPAIGNS}/{i}/publish", headers=headers)).status_code for i in ids]
    assert codes == [200, 200, 409]
    third = await database.fetch_one(
        AdvertisingCampaign.__table__.select().where(AdvertisingCampaign.id == ids[2])
    )
    assert third["status"] == "draft"
    assert (await client.post(CAMPAIGNS, json=campaign(), headers=headers)).status_code == 409
    rates = (await client.get("/advertising/rates", headers=headers)).json()
    assert rates["pro_allowance"] == {
        "remaining": 0,
        "campaign_types": ["featured", "map"],
        "radius_km": 35,
        "run_days": 7,
    }


@pytest.mark.asyncio
async def test_expired_pro_cannot_publish_a_saved_draft(venue):
    client, headers, bar_id, dpe = venue
    await buy_pro(client, headers, dpe)
    draft = (await client.post(CAMPAIGNS, json=campaign(), headers=headers)).json()["id"]
    await database.execute(
        BusinessPlanPurchase.__table__.update().values(ends_at=datetime.now(timezone.utc) - timedelta(seconds=1))
    )
    assert (await client.post(f"{CAMPAIGNS}/{draft}/publish", headers=headers)).status_code == 403


@pytest.mark.asyncio
async def test_highlight_is_served_once_in_range_with_real_venue_data(venue, monkeypatch):
    client, headers, bar_id, dpe = venue
    monkeypatch.setattr(plan_allowances, "has_location", AsyncMock(return_value=True))
    path = URL + "/highlight"
    beer = {"category": "cervejas"}
    assert (await client.post(path, json=beer, headers=headers)).status_code == 403
    await buy_pro(client, headers, dpe)
    assert (await client.post(path, json={"category": "drinks_trending"}, headers=headers)).status_code in (400, 422)
    plan_allowances.has_location.return_value = False
    assert (await client.post(path, json=beer, headers=headers)).status_code == 400
    plan_allowances.has_location.return_value = True
    created = await client.post(path, json=beer, headers=headers)
    assert created.status_code == 200, created.text
    assert created.json()["highlight"]["category"] == "cervejas"
    assert (await client.post(path, json=beer, headers=headers)).status_code == 409
    name = await database.fetch_val(Bar.__table__.select().with_only_columns(Bar.name).where(Bar.id == bar_id))
    nearby(monkeypatch, bar_id, 34_900)
    pin = (await client.get("/advertising/serve/map", params=POINT)).json()
    assert [(a["bar_name"], a["latitude"], a["longitude"]) for a in pin] == [(name, -19.9, -43.9)]
    home = (await client.get("/advertising/serve/featured", params=POINT)).json()
    assert [(a["category"], a["distance_km"]) for a in home] == [("cervejas", 34.9)]
    nearby(monkeypatch, bar_id, 35_100)
    assert (await client.get("/advertising/serve/map", params=POINT)).json() == []
    nearby(monkeypatch, bar_id, 10)
    await database.execute(
        AdvertisingCampaign.__table__.update().values(end_time=datetime.now(timezone.utc) - timedelta(seconds=1))
    )
    assert (await client.get("/advertising/serve/featured", params=POINT)).json() == []


@pytest.mark.asyncio
async def test_included_campaign_survives_inferred_type_resume_and_edits(venue):
    client, headers, _bar_id, dpe = venue
    await buy_pro(client, headers, dpe)
    body = campaign(distribution=[{"placement": "featured", "percentage": 100, "budget": 0}])
    del body["campaign_type"]
    created = await client.post(CAMPAIGNS, json=body, headers=headers)
    assert created.status_code == 201, created.text
    assert created.json()["campaign_type"] == "featured"
    url = f"{CAMPAIGNS}/{created.json()['id']}"
    assert (await client.post(url + "/publish", headers=headers)).status_code == 200
    table = AdvertisingCampaign.__table__
    past = datetime.now(timezone.utc) - timedelta(minutes=1)
    await database.execute(table.update().values(status="scheduled", start_time=past, end_time=past + timedelta(days=7)))
    assert (await client.post(url + "/pause", headers=headers)).status_code == 200
    await database.execute(table.update().values(paused_at=datetime.now(timezone.utc) - timedelta(hours=1)))
    assert (await client.post(url + "/resume", headers=headers)).status_code == 200
    renamed = await client.put(url, json={"name": "Novo"}, headers=headers)
    assert renamed.status_code == 200, renamed.text
    moved = await client.put(url, json={"distribution": body["distribution"]}, headers=headers)
    assert moved.status_code == 200, moved.text
    longer = {"end_time": (past + timedelta(days=30)).isoformat()}
    assert (await client.put(url, json=longer, headers=headers)).status_code == 400
