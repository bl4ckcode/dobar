from unittest.mock import MagicMock

import pytest

from app.bars_and_restaurants.services import staff_invitation_delivery as delivery
from app.errors import APIError


def test_email_uses_configured_smtp_and_acceptance_link(monkeypatch):
    monkeypatch.setenv("STAFF_INVITE_SMTP_PASSWORD", "test-password")
    monkeypatch.setenv("STAFF_INVITE_APP_URL", "https://app.example.test")
    smtp = MagicMock()
    client = smtp.return_value.__enter__.return_value
    monkeypatch.setattr(delivery.smtplib, "SMTP_SSL", smtp)
    delivery._send_email({"email": "person@example.test", "invitation_code": "abc-123"})
    client.login.assert_called_once_with("contato@dobar.app", "test-password")
    message = client.send_message.call_args.args[0]
    assert message["To"] == "person@example.test"
    assert "https://app.example.test/staff/invitations/accept?code=abc-123" in message.get_content()


@pytest.mark.asyncio
async def test_delivery_failure_is_visible_and_does_not_expose_secrets(monkeypatch):
    def fail(invitation):
        raise RuntimeError("secret@example.test secret-code")
    monkeypatch.setattr(delivery, "_send_email", fail)
    with pytest.raises(APIError) as caught:
        await delivery.deliver_staff_invitation({"email": "secret@example.test"})
    assert caught.value.status_code == 503
    assert "secret" not in str(caught.value)
