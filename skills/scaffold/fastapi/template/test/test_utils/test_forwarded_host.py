import asyncio
from typing import Any

import pytest
from starlette.types import Message

from app import ForwardedHostMiddleware


def host_for(trusted: str, client: tuple[str, int] | None) -> bytes | None:
    seen: dict[str, Any] = {}

    async def inner(scope: Any, *_args: Any) -> None:
        seen.update(scope)

    async def receive() -> Message:
        return {"type": "http.request"}

    async def send(_message: Message) -> None:
        return None

    headers = [(b"host", b"internal"), (b"x-forwarded-host", b"public.test, other")]
    scope = {"type": "http", "headers": headers, "client": client}
    asyncio.run(ForwardedHostMiddleware(inner, trusted=trusted)(scope, receive, send))
    return next((v for k, v in seen["headers"] if k == b"host"), None)


@pytest.mark.parametrize(
    ("trusted", "client", "expected"),
    [
        ("*", ("203.0.113.9", 1), b"public.test"),
        ("10.0.0.0/8", ("10.1.2.3", 1), b"public.test"),
        ("10.0.0.0/8", ("203.0.113.9", 1), b"internal"),
        ("10.0.0.0/8", None, b"internal"),
        ("10.0.0.0/8", ("not-an-ip", 1), b"internal"),
    ],
)
def test_rewrites_host_only_for_a_trusted_peer(
    trusted: str, client: tuple[str, int] | None, expected: bytes
) -> None:
    assert host_for(trusted, client) == expected
