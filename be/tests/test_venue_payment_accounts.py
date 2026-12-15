"""Venue payment accounts (Mercado Pago Split 1:1, spec M01): connect, callback,
status, internal credential lookup, and seller-bound charges. DPE is faked."""

import hashlib
import json
from datetime import datetime, timedelta
from urllib.parse import parse_qs, urlparse

import pytest

from conftest import create_test_token, test_database
from app.auth.auth_models import User
from app.auth.rbac_models import BarStaff, UserProfile
from app.bars_and_restaurants.models.relational_models import Bar, Order, UserDocument
from app.errors import APIError, ErrorCode
from app.payment import venue_account_routes
from app.payment import venue_accounts
from app.payment.dpe_client import DPE_SERVICE_SECRET
from app.payment.models import IdempotencyKey, PaymentOAuthState, VenuePaymentAccount
from app.payment.order_payments import charge_order

pytestmark = pytest.mark.asyncio

_counter = {"n": 0}


def _next():
    _counter["n"] += 1
    return _counter["n"]


class FakeDPE:
    def __init__(self):
        self.calls = []
        self.exchange_result = {
            "seller_credential": "sealed-1",
            "seller_user_id": "998877",
            "public_key": "APP_USR-pk",
            "live_mode": False,
            "can_refresh": True,
            "expires_at": "2027-06-12T00:00:00.000Z",
            "refresh_after": "2027-05-28T00:00:00.000Z",
        }
        self.refresh_result = {**self.exchange_result, "seller_credential": "sealed-2"}
        self.charge_result = {
            "status": "pending", "payment_id": "pay_mp", "gateway": "mercadopago",
            "gateway_id": "5000", "amount": 25.0, "currency": "BRL",
            "created_at": "2026-12-14T12:00:00", "pix_copia_e_cola": "000201",
        }

    async def mercadopago_authorization_url(self, state, code_challenge):
        self.calls.append(("authorize", state, code_challenge))
        return {"authorization_url": f"https://auth.mercadopago.com/authorization?state={state}"}

    async def mercadopago_exchange(self, code, code_verifier):
        self.calls.append(("exchange", code, code_verifier))
        return self.exchange_result

    async def mercadopago_refresh(self, seller_credential):
        self.calls.append(("refresh", seller_credential))
        return self.refresh_result

    async def charge(self, **kwargs):
        self.calls.append(("charge", kwargs))
        return self.charge_result


@pytest.fixture
def dpe(client, monkeypatch):
    fake = FakeDPE()
    monkeypatch.setattr(venue_account_routes, "database", test_database)
    monkeypatch.setattr(venue_account_routes, "get_dpe_client", lambda: fake)
    monkeypatch.delenv("MP_CONNECT_RETURN_URL", raising=False)
    return fake


@pytest.fixture
def mp_enabled(monkeypatch):
    monkeypatch.setenv("MERCADOPAGO_PURCHASES_ENABLED", "true")


async def make_user():
    n = _next()
    user_id = await test_database.execute(User.__table__.insert().values(
        firebase_uid=f"mp-uid-{n}", email=f"mp{n}@example.com", phone_number=f"+55118{n:08d}",
        is_active=True, email_verified=True, phone_verified=False,
    ))
    return {"id": user_id}


async def make_bar():
    n = _next()
    return await test_database.execute(Bar.__table__.insert().values(
        name=f"MP Bar {n}", address=f"{n} MP St", phone_number="+5511000000000",
        email=f"mp{n}@bar.test", owner_id=1,
    ))


async def add_staff(user, bar_id, role):
    await test_database.execute(BarStaff.__table__.insert().values(
        user_id=user["id"], bar_id=bar_id, role=role, is_active=True,
    ))


@pytest.fixture
async def venue():
    bar_id = await make_bar()
    owner = await make_user()
    await add_staff(owner, bar_id, "owner")
    return {"bar_id": bar_id, "owner": owner}


def auth(user):
    return {"Authorization": f"Bearer {create_test_token(user['id'])}"}


async def connect(client, venue):
    response = await client.post(
        f"/bars/{venue['bar_id']}/payment-account/mercadopago/connect", headers=auth(venue["owner"])
    )
    assert response.status_code == 200, response.text
    return parse_qs(urlparse(response.json()["authorization_url"]).query)["state"][0]


async def account(bar_id):
    return await test_database.fetch_one(VenuePaymentAccount.__table__.select().where(
        VenuePaymentAccount.bar_id == bar_id
    ))


# ------------------------------------------------------------------ connect


async def test_status_starts_not_connected(client, dpe, venue):
    response = await client.get(f"/bars/{venue['bar_id']}/payment-account", headers=auth(venue["owner"]))
    assert response.status_code == 200
    assert response.json()["status"] == "not_connected"


async def test_only_owner_can_start_connection(client, dpe, venue):
    admin = await make_user()
    await add_staff(admin, venue["bar_id"], "admin")
    response = await client.post(
        f"/bars/{venue['bar_id']}/payment-account/mercadopago/connect", headers=auth(admin)
    )
    assert response.status_code == 403
    stranger = await make_user()
    response = await client.post(
        f"/bars/{venue['bar_id']}/payment-account/mercadopago/connect", headers=auth(stranger)
    )
    assert response.status_code in (403, 404)
    assert dpe.calls == []


async def test_connect_stores_only_hashed_state_with_pkce(client, dpe, venue):
    state = await connect(client, venue)
    _, sent_state, challenge = dpe.calls[0]
    assert sent_state == state and len(challenge) == 43
    [row] = await test_database.fetch_all(PaymentOAuthState.__table__.select())
    assert row["state_hash"] == hashlib.sha256(state.encode()).hexdigest()
    assert row["bar_id"] == venue["bar_id"] and row["user_id"] == venue["owner"]["id"]


async def test_callback_connects_venue_once(client, dpe, venue, monkeypatch):
    monkeypatch.setenv("MP_CONNECT_RETURN_URL", "https://business.example.com/settings/payments")
    state = await connect(client, venue)

    response = await client.get(
        "/payments/mercadopago/callback", params={"code": "TG-code", "state": state}, follow_redirects=False
    )
    assert response.status_code == 302
    query = parse_qs(urlparse(response.headers["location"]).query)
    assert query == {"mercadopago": ["connected"], "bar_id": [str(venue["bar_id"])]}
    assert response.headers["location"].startswith("https://business.example.com/settings/payments?")
    assert dpe.calls[-1][0:2] == ("exchange", "TG-code") and dpe.calls[-1][2]

    row = await account(venue["bar_id"])
    assert row["status"] == "connected"
    assert row["sealed_credential"] == "sealed-1"
    assert row["seller_user_id"] == "998877"
    assert row["connected_by_user_id"] == venue["owner"]["id"]

    status = (await client.get(f"/bars/{venue['bar_id']}/payment-account", headers=auth(venue["owner"]))).json()
    assert status["status"] == "connected"
    assert "sealed" not in json.dumps(status)

    replay = await client.get(
        "/payments/mercadopago/callback", params={"code": "TG-code", "state": state}, follow_redirects=False
    )
    assert parse_qs(urlparse(replay.headers["location"]).query)["reason"] == ["invalid_state"]


@pytest.mark.parametrize("case", ["unknown", "expired", "denied", "not_owner", "exchange_failed"])
async def test_callback_failures(client, dpe, venue, case):
    state = await connect(client, venue)
    params = {"code": "TG-code", "state": state}
    if case == "unknown":
        params["state"] = "x" * 43
    elif case == "expired":
        await test_database.execute(PaymentOAuthState.__table__.update().values(
            expires_at=datetime.utcnow() - timedelta(seconds=1)
        ))
    elif case == "denied":
        params = {"error": "access_denied", "state": state}
    elif case == "not_owner":
        await test_database.execute(BarStaff.__table__.update().where(
            BarStaff.user_id == venue["owner"]["id"]
        ).values(is_active=False))
    elif case == "exchange_failed":
        dpe.exchange_result = {"status": "error", "error_code": "SELLER_UNAUTHORIZED"}

    response = await client.get("/payments/mercadopago/callback", params=params)
    assert response.status_code == 400
    assert response.json()["mercadopago"] == "error"
    assert await account(venue["bar_id"]) is None


async def test_disconnect(client, dpe, venue):
    state = await connect(client, venue)
    await client.get("/payments/mercadopago/callback", params={"code": "c", "state": state})
    response = await client.delete(
        f"/bars/{venue['bar_id']}/payment-account/mercadopago", headers=auth(venue["owner"])
    )
    assert response.status_code == 200
    assert response.json()["status"] == "disconnected"
    row = await account(venue["bar_id"])
    assert row["sealed_credential"] is None


async def test_internal_credential_lookup(client, dpe, venue):
    state = await connect(client, venue)
    await client.get("/payments/mercadopago/callback", params={"code": "c", "state": state})
    path = "/payments/internal/mercadopago/sellers/998877/credential"

    assert (await client.get(path)).status_code == 401
    assert (await client.get(path, headers={"X-Service-Auth": "wrong"})).status_code == 401
    found = await client.get(path, headers={"X-Service-Auth": DPE_SERVICE_SECRET})
    assert found.status_code == 200 and found.json() == {"seller_credential": "sealed-1"}
    missing = await client.get(
        "/payments/internal/mercadopago/sellers/111/credential", headers={"X-Service-Auth": DPE_SERVICE_SECRET}
    )
    assert missing.status_code == 404


# ------------------------------------------------------------------ charges


@pytest.fixture
async def order(venue):
    payer = await make_user()
    await test_database.execute(UserProfile.__table__.insert().values(user_id=payer["id"], display_name="Cliente Teste"))
    await test_database.execute(UserDocument.__table__.insert().values(user_id=payer["id"], type="cpf", number="529.982.247-25"))
    now = datetime.utcnow()
    order_id = await test_database.execute(Order.__table__.insert().values(
        user_id=payer["id"], bar_id=venue["bar_id"], status="pending", payment_status="pending",
        total_price=25.00, subtotal=25.00, tax=0, order_type="pickup", created_at=now, updated_at=now,
    ))
    return {"id": order_id, "user_id": payer["id"], "bar_id": venue["bar_id"]}


async def connect_directly(bar_id, refresh_after=None, credential="sealed-1"):
    now = datetime.utcnow()
    await test_database.execute(VenuePaymentAccount.__table__.insert().values(
        bar_id=bar_id, provider="mercadopago", status="connected", seller_user_id="998877",
        sealed_credential=credential, public_key="APP_USR-pk", can_refresh=True, live_mode=False,
        expires_at=now + timedelta(days=100), refresh_after=refresh_after or now + timedelta(days=80),
        connected_at=now, updated_at=now,
    ))


async def test_flag_off_keeps_pagarme_path(dpe, order, monkeypatch):
    monkeypatch.delenv("MERCADOPAGO_PURCHASES_ENABLED", raising=False)
    await connect_directly(order["bar_id"])
    await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "pix"})
    _, kwargs = dpe.calls[-1]
    assert "seller_credential" not in kwargs


async def test_unconnected_venue_cannot_charge_and_leaves_no_attempt(dpe, order, mp_enabled):
    with pytest.raises(APIError) as error:
        await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "pix"})
    assert error.value.error_code == ErrorCode.VENUE_PAYMENTS_UNAVAILABLE
    assert error.value.status_code == 409
    assert dpe.calls == []
    assert await test_database.fetch_all(IdempotencyKey.__table__.select()) == []


async def test_connected_venue_charge_carries_credential(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"])
    result = await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "pix"})
    _, kwargs = dpe.calls[-1]
    assert kwargs["seller_credential"] == "sealed-1"
    assert result["payment_id"] == "pay_mp"


async def test_due_credential_is_refreshed_before_charge(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"], refresh_after=datetime.utcnow() - timedelta(minutes=1))
    await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "pix"})
    assert dpe.calls[0] == ("refresh", "sealed-1")
    assert dpe.calls[-1][1]["seller_credential"] == "sealed-2"
    assert (await account(order["bar_id"]))["sealed_credential"] == "sealed-2"


async def test_revoked_authorization_needs_reconnection(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"], refresh_after=datetime.utcnow() - timedelta(minutes=1))
    dpe.refresh_result = {"status": "error", "error_code": "SELLER_UNAUTHORIZED"}
    with pytest.raises(APIError) as error:
        await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "pix"}, key="k1")
    assert error.value.error_code == ErrorCode.VENUE_PAYMENTS_UNAVAILABLE
    assert [c[0] for c in dpe.calls] == ["refresh"]
    assert (await account(order["bar_id"]))["status"] == "needs_reconnection"

    # After the owner reconnects, a new attempt is not blocked by the failed one.
    await test_database.execute(VenuePaymentAccount.__table__.update().values(
        status="connected", sealed_credential="sealed-3", refresh_after=datetime.utcnow() + timedelta(days=80)
    ))
    await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "pix"}, key="k2")
    assert dpe.calls[-1][1]["seller_credential"] == "sealed-3"


async def test_provider_rejecting_credential_marks_reconnection(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"])
    dpe.charge_result = {"status": "error", "http_status": 409, "error_code": "SELLER_UNAUTHORIZED",
                         "message": "revoked"}
    with pytest.raises(APIError) as error:
        await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "pix"})
    assert error.value.error_code == ErrorCode.VENUE_PAYMENTS_UNAVAILABLE
    assert (await account(order["bar_id"]))["status"] == "needs_reconnection"


async def test_stale_failure_cannot_disable_a_newer_credential(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"])
    await venue_accounts.mark_needs_reconnection(test_database, order["bar_id"], "SELLER_UNAUTHORIZED", "older-credential")
    assert (await account(order["bar_id"]))["status"] == "connected"
    await venue_accounts.mark_needs_reconnection(test_database, order["bar_id"], "SELLER_UNAUTHORIZED", "sealed-1")
    assert (await account(order["bar_id"]))["status"] == "needs_reconnection"


async def test_expired_credential_fails_before_checkout_commits(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"])
    await test_database.execute(VenuePaymentAccount.__table__.update().values(
        expires_at=datetime.utcnow() - timedelta(minutes=1), can_refresh=False))
    with pytest.raises(APIError) as error:
        await venue_accounts.ensure_venue_can_take_payments(test_database, order["bar_id"], dpe)
    assert error.value.error_code == ErrorCode.VENUE_PAYMENTS_UNAVAILABLE


async def test_non_string_card_fields_are_a_validation_error(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"])
    with pytest.raises(APIError) as error:
        await charge_order(test_database, dpe, order["user_id"], order["id"],
                           {"type": "card", "token": "tok", "provider_method_id": 25})
    assert error.value.status_code == 422 or error.value.error_code == ErrorCode.VALIDATION_ERROR


async def test_mercadopago_card_requires_fresh_token_and_method(dpe, order, mp_enabled):
    await connect_directly(order["bar_id"])
    with pytest.raises(APIError):
        await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "card", "payment_method_id": 3})
    with pytest.raises(APIError):
        await charge_order(test_database, dpe, order["user_id"], order["id"], {"type": "card", "token": "abc"})
    await charge_order(
        test_database, dpe, order["user_id"], order["id"],
        {"type": "card", "token": "ff8080814c11e237014c1ff593b57b4d", "provider_method_id": "master", "issuer_id": 25},
    )
    method = dpe.calls[-1][1]["payment_method"]
    assert method == {"type": "card", "installments": 1, "token": "ff8080814c11e237014c1ff593b57b4d",
                      "provider_method_id": "master", "issuer_id": "25"}


def test_charge_schema_keeps_mercadopago_card_fields():
    from pydantic import ValidationError
    from app.payment.schemas import DPEPaymentMethod

    method = DPEPaymentMethod(type="card", token="ff80", provider_method_id="master", issuer_id="25")
    assert method.model_dump(mode="json", exclude_none=True) == {
        "type": "card", "token": "ff80", "installments": 1, "provider_method_id": "master", "issuer_id": "25",
    }
    with pytest.raises(ValidationError):
        DPEPaymentMethod(type="card", provider_method_id="Master Card")


async def test_checkout_config_for_customers(client, dpe, venue, monkeypatch):
    customer = await make_user()
    url = f"/bars/{venue['bar_id']}/payment-config"
    assert (await client.get(url)).status_code in (401, 403)

    monkeypatch.delenv("MERCADOPAGO_PURCHASES_ENABLED", raising=False)
    response = await client.get(url, headers=auth(customer))
    assert response.json() == {"provider": "pagarme", "available": True, "public_key": None, "saved_cards": True}

    monkeypatch.setenv("MERCADOPAGO_PURCHASES_ENABLED", "true")
    response = await client.get(url, headers=auth(customer))
    assert response.json() == {"provider": "mercadopago", "available": False, "public_key": None, "saved_cards": False}

    await connect_directly(venue["bar_id"])
    response = await client.get(url, headers=auth(customer))
    assert response.status_code == 200
    assert response.json() == {
        "provider": "mercadopago", "available": True, "public_key": "APP_USR-pk", "saved_cards": False,
    }
    assert "sealed" not in response.text


async def test_due_refresh_worker_pass(dpe, venue, mp_enabled):
    await connect_directly(venue["bar_id"], refresh_after=datetime.utcnow() - timedelta(minutes=1))
    assert await venue_accounts.refresh_due_accounts(test_database, dpe) == 1
    assert (await account(venue["bar_id"]))["sealed_credential"] == "sealed-2"


# ------------------------------------------------- disconnect with payments in flight


async def _pending_payment(order):
    await test_database.execute(Order.__table__.update().where(Order.id == order["id"]).values(
        payment_id="pay_mp", payment_status="pending", updated_at=datetime.utcnow()))


async def test_disconnect_keeps_read_access_while_a_payment_is_pending(client, dpe, venue, order):
    await connect_directly(venue["bar_id"])
    await _pending_payment(order)
    await venue_accounts.disconnect(test_database, venue["bar_id"])

    row = await account(venue["bar_id"])
    assert row["status"] == "disconnected"
    assert await venue_accounts.connected_account(test_database, venue["bar_id"]) is None  # no new purchases
    assert await venue_accounts.credential_for_seller(test_database, "998877") == "sealed-1"

    # Once nothing is pending, the purge drops the credential.
    assert await venue_accounts.purge_settled_credentials(test_database) == 0
    await test_database.execute(Order.__table__.update().where(Order.id == order["id"]).values(payment_status="paid"))
    assert await venue_accounts.purge_settled_credentials(test_database) == 1
    assert (await account(venue["bar_id"]))["sealed_credential"] is None
    assert await venue_accounts.credential_for_seller(test_database, "998877") is None


async def test_switching_seller_is_refused_while_a_payment_is_pending(client, dpe, venue, order):
    await connect_directly(venue["bar_id"])
    await _pending_payment(order)
    dpe.exchange_result = {**dpe.exchange_result, "seller_user_id": "555", "seller_credential": "sealed-b"}
    state = await connect(client, venue)
    response = await client.get(
        "/payments/mercadopago/callback", params={"code": "c", "state": state})
    assert response.status_code == 400 and response.json()["reason"] == "payments_pending"
    assert (await account(venue["bar_id"]))["sealed_credential"] == "sealed-1"


async def test_callback_after_a_later_disconnect_is_rejected(client, dpe, venue):
    await connect_directly(venue["bar_id"])
    state = await connect(client, venue)
    await venue_accounts.disconnect(test_database, venue["bar_id"])
    response = await client.get(
        "/payments/mercadopago/callback", params={"code": "c", "state": state})
    assert response.status_code == 400 and response.json()["reason"] == "connection_changed"
    assert (await account(venue["bar_id"]))["status"] == "disconnected"
