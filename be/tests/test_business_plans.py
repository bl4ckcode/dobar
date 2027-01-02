from datetime import datetime, timezone, timedelta
from unittest.mock import AsyncMock

import pytest
from test_advertising_contract import _make_bar_owner, _seed_region_pricing

from app.advertising.models import BusinessPlanPurchase, AdvertisingSubscription
from app.advertising.services import business_plans as plans
from app.advertising import business_plan_routes
from app.database import database

URL = "/advertising/business-plans"
WEBHOOK = "/payments/internal/mercadopago/plans"
AUTH = {"X-Service-Auth": "plan-test-secret"}
PRO = {"plan": "pro", "cycle": "monthly", "pro_pricing": False}
PRO_YEAR = {**PRO, "cycle": "annual"}
MASTER = {"plan": "master", "cycle": "annual", "pro_pricing": True}


@pytest.fixture
async def venue(auth_client, test_bar_in_db, monkeypatch):
    client, headers, user = auth_client
    bar_id = test_bar_in_db["id"]
    await database.execute("UPDATE bars SET country_code='BR' WHERE id=:bar", {"bar": bar_id})
    await _make_bar_owner(user["id"], bar_id)
    await _seed_region_pricing()
    monkeypatch.setenv("MERCADOPAGO_PLANS_ENABLED", "true")
    monkeypatch.setattr(business_plan_routes, "DPE_SERVICE_SECRET", AUTH["X-Service-Auth"])
    dpe = AsyncMock()
    dpe.plan_checkout.return_value = "https://www.mercadopago.com.br/checkout"
    monkeypatch.setattr(plans, "get_dpe_client", lambda: dpe)
    return client, {**headers, "X-Bar-Id": str(bar_id)}, bar_id, dpe


def approved(dpe, payment_id):
    ref, _, _, amount = dpe.plan_checkout.call_args.args
    return dict(reference=ref, payment_id=payment_id, amount_cents=amount, status="approved", currency="BRL")


@pytest.mark.asyncio
async def test_venue_pro_and_ad_entitlements(venue):
    client, headers, bar_id, dpe = venue
    for _ in range(2):
        response = await client.post(URL + "/checkout", headers=headers, json=PRO_YEAR)
        assert response.status_code == 200, response.text
    assert dpe.plan_checkout.await_count == 1
    event = approved(dpe, "100")
    assert event["amount_cents"] == 58800
    assert (await client.post(WEBHOOK, json=event)).status_code == 401
    for key, value in (("amount_cents", 1), ("currency", "USD")):
        assert (await client.post(WEBHOOK, json={**event, key: value}, headers=AUTH)).status_code == 409
    assert (await client.get(URL, headers=headers)).json()["pending"] is True
    for _ in range(2):
        response = await client.post(WEBHOOK, json=event, headers=AUTH)
        assert response.status_code == 200, response.text
    body = (await client.get(URL, headers=headers)).json()
    assert body["tier"] == "regular" and body["pro_until"] and not body["pending"]
    assert [o["amount_cents"] for o in body["offers"]] == [4900, 58800, 19900, 238800, 59900, 718800]
    assert (await client.post(URL + "/checkout", headers=headers, json=PRO)).status_code == 409
    assert (await client.post(URL + "/checkout", headers=headers, json=MASTER)).status_code == 200
    ad = approved(dpe, "101")
    assert ad["amount_cents"] == 238800
    response = await client.post(WEBHOOK, json=ad, headers=AUTH)
    assert response.status_code == 200, response.text
    sub = await plans.current_ad(bar_id, datetime.now(timezone.utc))
    assert sub["tier"] == "master" and sub["credits"]["featured_hours"] == 4
    await database.execute(AdvertisingSubscription.__table__.update().values(credits={"featured_hours": 1}))
    assert (await client.post(WEBHOOK, json=ad, headers=AUTH)).status_code == 200
    sub = await plans.current_ad(bar_id, datetime.now(timezone.utc))
    assert sub["credits"]["featured_hours"] == 1
    assert (
        await client.post(WEBHOOK, json={**ad, "status": "in_mediation"}, headers=AUTH)
    ).status_code == 200
    assert (await client.get(URL, headers=headers)).json()["tier"] == "regular"
    assert (await client.post(WEBHOOK, json=ad, headers=AUTH)).status_code == 200
    assert (await plans.current_ad(bar_id, datetime.now(timezone.utc)))["credits"]["featured_hours"] == 1
    sub = await plans.current_ad(bar_id, datetime.now(timezone.utc) + timedelta(days=40))
    assert sub["credits"]["featured_hours"] == 4
    assert (await client.post(WEBHOOK, json={**ad, "status": "refunded"}, headers=AUTH)).status_code == 200
    assert (await client.post(WEBHOOK, json=ad, headers=AUTH)).status_code == 200
    body = (await client.get(URL, headers=headers)).json()
    assert body["tier"] == "regular" and body["pro_until"]


@pytest.mark.asyncio
async def test_checkout_scope_and_expiry(venue, second_test_bar_in_db):
    client, headers, bar_id, dpe = venue
    assert (
        await client.get(URL, params={"bar_id": second_test_bar_in_db["id"]}, headers=headers)
    ).status_code == 403
    assert (await client.post(URL + "/checkout", headers=headers, json=MASTER)).status_code == 409
    response = await client.post(URL + "/checkout", headers=headers, json={**PRO, "amount_cents": 1})
    assert response.status_code in (400, 422)
    assert not dpe.plan_checkout.called
    assert (await client.post(URL + "/checkout", headers=headers, json=PRO)).status_code == 200
    assert (await client.post(WEBHOOK, json=approved(dpe, "200"), headers=AUTH)).status_code == 200
    await database.execute(
        BusinessPlanPurchase.__table__.update().values(
            ends_at=datetime.now(timezone.utc) - timedelta(seconds=5)
        )
    )
    assert (await client.post(URL + "/checkout", headers=headers, json=MASTER)).status_code == 409


@pytest.mark.asyncio
async def test_late_approval_does_not_extend_or_replace_active_pro(venue):
    client, headers, bar_id, dpe = venue
    await client.post(URL + "/checkout", headers=headers, json=PRO)
    old = approved(dpe, "310")
    await database.execute(
        BusinessPlanPurchase.__table__.update().values(
            created_at=datetime.now(timezone.utc) - timedelta(hours=2)
        )
    )
    assert (await client.get(URL, headers=headers)).json()["last_status"] == "expired"
    await client.post(URL + "/checkout", headers=headers, json=PRO)
    new = approved(dpe, "311")
    assert new["reference"] != old["reference"]
    await client.post(WEBHOOK, json=new, headers=AUTH)
    until = await plans.pro_until(bar_id, datetime.now(timezone.utc))
    assert until
    for event in (old, old, {**new, "payment_id": "312"}):
        assert (await client.post(WEBHOOK, json=event, headers=AUTH)).status_code == 200
    assert await plans.pro_until(bar_id, datetime.now(timezone.utc)) == until
    assert [
        r["review_payment_ids"]
        for r in await database.fetch_all(
            BusinessPlanPurchase.__table__.select().order_by(BusinessPlanPurchase.created_at)
        )
    ] == [["310"], ["312"]]


@pytest.mark.asyncio
async def test_plan_dpe_contract():
    import httpx
    import json
    from app.payment.dpe_client import DPEClient
    from app.errors import APIError

    def handler(request):
        assert request.url.path == "/mercadopago/plans/checkout"
        assert request.headers["X-Service-Auth"] == "test-credential"
        assert request.headers["X-Idempotency-Key"] == "test-reference"
        body = json.loads(request.content)
        assert body == dict(reference="test-reference", plan="pro", cycle="monthly", amount_cents=4900)
        return httpx.Response(200, json={"checkout_url": "https://example.invalid/checkout"})

    dpe = DPEClient(service_secret="test-credential")
    async with httpx.AsyncClient(
        transport=httpx.MockTransport(handler), base_url="https://dpe.invalid"
    ) as client:
        dpe._client = client
        with pytest.raises(APIError) as error:
            await dpe.plan_checkout("test-reference", "pro", "monthly", 4900)
        assert error.value.status_code == 503


@pytest.mark.asyncio
async def test_annual_discount_requires_pro_to_cover_the_term(venue):
    client, headers, bar_id, dpe = venue
    free = (await client.get(URL, headers=headers)).json()["offers"]
    assert [o["amount_cents"] for o in free] == [4900, 58800, 24900, 298800, 74900, 898800]
    assert [o["pro_cents"] for o in free] == [None, None, 19900, 238800, 59900, 718800]
    await client.post(URL + "/checkout", headers=headers, json=PRO)
    await client.post(WEBHOOK, json=approved(dpe, "400"), headers=AUTH)
    member = (await client.get(URL, headers=headers)).json()["offers"]
    assert [o["amount_cents"] for o in member] == [4900, 58800, 19900, 298800, 59900, 898800]
    assert (await client.post(URL + "/checkout", headers=headers, json=MASTER)).status_code == 409
    monthly = {**MASTER, "cycle": "monthly"}
    assert (await client.post(URL + "/checkout", headers=headers, json=monthly)).status_code == 200
    assert dpe.plan_checkout.call_args.args[-1] == 19900
