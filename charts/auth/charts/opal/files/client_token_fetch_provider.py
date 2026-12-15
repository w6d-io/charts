"""OPAL fetch provider that adds the OPAL client's own token to its data fetches.

jinbe used to put "Authorization: Bearer <client token>" in every data source entry it publishes.
opal-server logs the entries it publishes and opal-client prints entry configs in its tracebacks, so
the token reached the logs. jinbe now publishes entries that only name this provider
({"fetcher": "ClientTokenFetchProvider"}) and carry no credential: the client adds its own token
(OPAL_CLIENT_TOKEN) when it fetches.

OPAL extension point: the client loads every fetch provider class found in the modules listed in
OPAL_FETCH_PROVIDER_MODULES, and an entry picks one by its "fetcher" name.

The token only goes to the origins (scheme://host[:port], comma separated) listed in
OPAL_CLIENT_TOKEN_FETCH_ORIGINS, read again on each fetch, so an entry that names this provider with
another URL never gets it. It is set on the HTTP session, never in the event config that OPAL logs,
and never held in a local variable that a diagnose traceback would print.
"""

import os
from urllib.parse import urlsplit

from opal_client.config import opal_client_config
from opal_common.fetcher.providers.http_fetch_provider import HttpFetchProvider

ORIGINS_ENV = "OPAL_CLIENT_TOKEN_FETCH_ORIGINS"


def _origin(url: str) -> str:
    """scheme://hostname[:port] in lower case, or "" when the URL has no usable origin."""
    try:
        parts = urlsplit(url.strip())
        port = parts.port
    except (AttributeError, ValueError):
        return ""
    if not parts.scheme or not parts.hostname:
        return ""
    origin = f"{parts.scheme.lower()}://{parts.hostname.lower()}"
    return origin if port is None else f"{origin}:{port}"


def _allowed(url: str) -> bool:
    """Whether the URL's origin is listed in OPAL_CLIENT_TOKEN_FETCH_ORIGINS (read on each call)."""
    allowed = {_origin(o) for o in os.environ.get(ORIGINS_ENV, "").split(",")} - {""}
    return _origin(url) in allowed


def _authorization() -> dict:
    """The client's bearer header, or nothing when the client has no token."""
    if not opal_client_config.CLIENT_TOKEN:
        return {}
    return {"Authorization": "Bearer " + opal_client_config.CLIENT_TOKEN}


class ClientTokenFetchProvider(HttpFetchProvider):
    """HttpFetchProvider that sends the OPAL client token to the allowed origins only."""

    async def __aenter__(self):
        await super().__aenter__()
        if _allowed(self._url):
            self._session.headers.update(_authorization())
        return self
