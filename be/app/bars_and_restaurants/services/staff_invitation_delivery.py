import asyncio
import os
import smtplib
import ssl
from email.message import EmailMessage
from urllib.parse import urlencode, urlsplit

from ...errors import APIError, ErrorCode


def _send_email(invitation):
    host = os.getenv("STAFF_INVITE_SMTP_HOST", "smtp.hostinger.com")
    username = os.getenv("STAFF_INVITE_SMTP_USER", "contato@dobar.app")
    password = os.getenv("STAFF_INVITE_SMTP_PASSWORD")
    base_url = os.getenv("STAFF_INVITE_APP_URL", "")
    parsed = urlsplit(base_url)
    if not password or parsed.scheme != "https" or not parsed.netloc or parsed.query or parsed.fragment:
        raise ValueError("Invitation email configuration is incomplete")
    link = f"{base_url.rstrip('/')}/staff/invitations/accept?{urlencode({'code': invitation['invitation_code']})}"
    message = EmailMessage()
    message["From"] = username
    message["To"] = invitation["email"]
    message["Subject"] = "Você recebeu um convite para a equipe no Dobar"
    message.set_content(
        "Você recebeu um convite para fazer parte de uma equipe no Dobar.\n\n"
        f"Para aceitar, acesse: {link}\n\n"
        "Entre com a conta vinculada ao email que recebeu este convite. "
        "O convite expira em 7 dias.\n\nEquipe Dobar"
    )
    with smtplib.SMTP_SSL(host, 465, timeout=15, context=ssl.create_default_context()) as smtp:
        smtp.login(username, password)
        smtp.send_message(message)


async def deliver_staff_invitation(invitation):
    if not invitation["email"]:
        return
    try:
        await asyncio.to_thread(_send_email, invitation)
    except Exception:
        raise APIError(503, ErrorCode.SERVER_UNAVAILABLE, "Could not send invitation email; please retry") from None
