import asyncio
from typing import Any

import pytest

from app import ForwardedHostMiddleware


def run(trusted: str, client: tuple[str, int] | None) -> dict[str, Any]:
    seen: dict[str, Any] = {}

    async def inner(scope: Any, receive: Any, send: Any) -> None:
        seen.update(scope)

    async def noop(*_args: Any) -> None:
        return None

    scope: dict[str, Any] = {
        "type": "http",
        "headers": [(b"host", b"internal"), (b"x-forwarded-host", b"public.test, other")],
        "client": client,
    }
    asyncio.run(ForwardedHostMiddleware(inner, trusted=trusted)(scope, noop, noop))
    return seen


def host_of(scope: dict[str, Any]) -> bytes | None:
    return next((v for k, v in scope["headers"] if k == b"host"), None)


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
    assert host_of(run(trusted, client)) == expected
