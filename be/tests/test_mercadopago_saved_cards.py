"""Per-venue Mercado Pago saved cards: consent, save, charge with CVV token, delete.
DPE is faked; Mercado Pago owns the card, we keep brand/last four/expiry + consent."""

from datetime import datetime, timedelta

import pytest

from conftest import test_database
from app.auth.rbac_models import UserProfile
from app.bars_and_restaurants.models.relational_models import Bar, Order, UserDocument
from app.errors import APIError
from app.payment import routes, venue_accounts
from app.payment.models import PaymentCard, VenuePaymentAccount
from app.payment.order_payments import charge_order
from app.payment.schemas import CARD_CONSENT_VERSION

pytestmark = pytest.mark.asyncio

_n = {"v": 0}


class FakeDPE:
    def __init__(self):
        self.saved = []
        self.deleted = []
        self.delete_result = {"deleted": True}
        self.save_result = {
            "customer_id": "cust-1", "card_id": "card-1", "last_four": "6351",
            "brand": "master", "exp_month": 11, "exp_year": 2030, "issuer_id": "24",
        }
        self.charges = []

    async def mercadopago_save_card(self, credential, token, customer, key, customer_id=None):
        self.saved.append({"credential": credential, "token": token, "customer_id": customer_id})
        return self.save_result

    async def mercadopago_delete_card(self, credential, customer_id, card_id):
        self.deleted.append((credential, customer_id, card_id))
        return self.delete_result

    async def charge(self, **kwargs):
        self.charges.append(kwargs)
        return {"status": "pending", "payment_id": "pay_mp", "gateway": "mercadopago",
                "gateway_id": "1", "amount": 25.0, "currency": "BRL",
                "created_at": "2026-12-19T12:00:00"}


@pytest.fixture
def dpe(monkeypatch):
    fake = FakeDPE()
    monkeypatch.setenv("MERCADOPAGO_PURCHASES_ENABLED", "true")
    monkeypatch.setattr(routes, "database", test_database)
    monkeypatch.setattr(routes, "get_dpe_client", lambda: fake)
    return fake


@pytest.fixture(autouse=True)
async def profile(test_user_in_db):
    uid = test_user_in_db["id"]
    await test_database.execute(UserProfile.__table__.insert().values(user_id=uid, display_name="Cliente Teste"))
    await test_database.execute(UserDocument.__table__.insert().values(user_id=uid, type="cpf", number="52998224725"))


async def make_venue(connected=True):
    _n["v"] += 1
    bar_id = await test_database.execute(Bar.__table__.insert().values(
        name=f"Saved Card Bar {_n['v']}", address=f"{_n['v']} SC St", phone_number="+5511000000000",
        email=f"sc{_n['v']}@bar.test", owner_id=1))
    if connected:
        now = datetime.utcnow()
        await test_database.execute(VenuePaymentAccount.__table__.insert().values(
            bar_id=bar_id, provider="mercadopago", status="connected", seller_user_id="998877",
            sealed_credential="sealed-1", public_key="APP_USR-pk", can_refresh=True, live_mode=False,
            expires_at=now + timedelta(days=100), refresh_after=now + timedelta(days=80),
            connected_at=now, updated_at=now))
    return bar_id


def body(bar_id, token="tok-1", version=CARD_CONSENT_VERSION):
    return {"bar_id": bar_id, "card_token": token, "consent_version": version}


async def test_save_records_consent_and_keeps_no_card_data(client, auth_headers, dpe):
    bar_id = await make_venue()
    response = await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)
    assert response.status_code == 201, response.text
    data = response.json()
    assert (data["provider"], data["bar_id"], data["last_four"], data["brand"]) == ("mercadopago", bar_id, "6351", "master")
    assert data["is_usable"] is True and data["consented_at"]
    row = await test_database.fetch_one(PaymentCard.__table__.select().where(PaymentCard.id == data["id"]))
    assert row["consent_version"] == CARD_CONSENT_VERSION
    assert (row["provider_customer_id"], row["provider_card_id"]) == ("cust-1", "card-1")
    assert dpe.saved[0]["credential"] == "sealed-1"


async def test_outdated_consent_text_is_refused(client, auth_headers, dpe):
    bar_id = await make_venue()
    response = await client.post("/me/cards/mercadopago", json=body(bar_id, version="2000-01"), headers=auth_headers)
    assert response.status_code == 422
    assert dpe.saved == []


async def test_unconnected_venue_cannot_save(client, auth_headers, dpe):
    bar_id = await make_venue(connected=False)
    response = await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)
    assert response.status_code == 409
    assert dpe.saved == []


async def test_second_card_reuses_the_venue_customer(client, auth_headers, dpe):
    bar_id = await make_venue()
    await client.post("/me/cards/mercadopago", json=body(bar_id, "tok-1"), headers=auth_headers)
    dpe.save_result = {**dpe.save_result, "card_id": "card-2"}
    await client.post("/me/cards/mercadopago", json=body(bar_id, "tok-2"), headers=auth_headers)
    assert dpe.saved[1]["customer_id"] == "cust-1"


async def test_list_shows_venue_name(client, auth_headers, dpe):
    bar_id = await make_venue()
    await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)
    cards = (await client.get("/me/cards", headers=auth_headers)).json()
    assert cards[0]["bar_name"].startswith("Saved Card Bar")


async def test_delete_removes_card_at_provider_first(client, auth_headers, dpe):
    bar_id = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    response = await client.delete(f"/me/cards/{card['id']}", headers=auth_headers)
    assert response.status_code == 204
    assert dpe.deleted == [("sealed-1", "cust-1", "card-1")]
    assert (await client.get("/me/cards", headers=auth_headers)).json() == []


async def test_delete_keeps_card_when_provider_is_down(client, auth_headers, dpe):
    bar_id = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    dpe.delete_result = {"status": "error", "error_code": "SERVER_UNAVAILABLE", "http_status": 503}
    response = await client.delete(f"/me/cards/{card['id']}", headers=auth_headers)
    assert response.status_code == 503
    assert len((await client.get("/me/cards", headers=auth_headers)).json()) == 1


@pytest.mark.parametrize("code", ["NOT_FOUND", "SELLER_UNAUTHORIZED"])
async def test_delete_succeeds_when_card_is_gone_or_venue_disconnected(client, auth_headers, dpe, code):
    bar_id = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    dpe.delete_result = {"status": "error", "error_code": code, "http_status": 404}
    assert (await client.delete(f"/me/cards/{card['id']}", headers=auth_headers)).status_code == 204


async def make_order(user_id, bar_id):
    now = datetime.utcnow()
    return await test_database.execute(Order.__table__.insert().values(
        user_id=user_id, bar_id=bar_id, status="pending", payment_status="pending",
        total_price=25.00, subtotal=25.00, tax=0, order_type="pickup", created_at=now, updated_at=now))


async def test_saved_card_pays_as_customer_at_its_venue(client, auth_headers, dpe, test_user_in_db):
    bar_id = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    order_id = await make_order(test_user_in_db["id"], bar_id)
    await charge_order(test_database, dpe, test_user_in_db["id"], order_id,
                       {"type": "card", "payment_method_id": card["id"], "token": "cvv-token"})
    method = dpe.charges[0]["payment_method"]
    assert method["customer_id"] == "cust-1" and method["token"] == "cvv-token"
    assert method["provider_method_id"] == "master" and method["issuer_id"] == "24"


async def test_saved_card_is_refused_at_another_venue(client, auth_headers, dpe, test_user_in_db):
    bar_id = await make_venue()
    other = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    order_id = await make_order(test_user_in_db["id"], other)
    with pytest.raises(APIError):
        await charge_order(test_database, dpe, test_user_in_db["id"], order_id,
                           {"type": "card", "payment_method_id": card["id"], "token": "cvv-token"})
    assert dpe.charges == []


async def test_saved_card_needs_a_fresh_cvv_token(client, auth_headers, dpe, test_user_in_db):
    bar_id = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    order_id = await make_order(test_user_in_db["id"], bar_id)
    with pytest.raises(APIError):
        await charge_order(test_database, dpe, test_user_in_db["id"], order_id,
                           {"type": "card", "payment_method_id": card["id"]})


async def test_same_key_retry_replays_result_after_card_removed(client, auth_headers, dpe, test_user_in_db):
    bar_id = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    order_id = await make_order(test_user_in_db["id"], bar_id)
    method = {"type": "card", "payment_method_id": card["id"], "token": "cvv-token"}
    first = await charge_order(test_database, dpe, test_user_in_db["id"], order_id, method, key="k1")
    await client.delete(f"/me/cards/{card['id']}", headers=auth_headers)
    again = await charge_order(test_database, dpe, test_user_in_db["id"], order_id, method, key="k1")
    assert again["status"] == first["status"] and len(dpe.charges) == 1
    with pytest.raises(APIError):  # a different request still needs the live card
        await charge_order(test_database, dpe, test_user_in_db["id"], order_id,
                           {**method, "token": "other"}, key="k1")


async def test_delete_flags_account_when_seller_authorization_fails(client, auth_headers, dpe):
    bar_id = await make_venue()
    card = (await client.post("/me/cards/mercadopago", json=body(bar_id), headers=auth_headers)).json()
    dpe.delete_result = {"status": "error", "error_code": "SELLER_UNAUTHORIZED", "http_status": 401}
    assert (await client.delete(f"/me/cards/{card['id']}", headers=auth_headers)).status_code == 204
    account = await venue_accounts.get_account(test_database, bar_id)
    assert account["status"] == venue_accounts.NEEDS_RECONNECTION
