"""Tests for files/client_token_fetch_provider.py, run inside the opal-client image by run.sh.

Plain asserts, no pytest (the image has no test runner): one PASS/FAIL line per case, exit 1 at the
first failure. The test serves its own HTTP endpoint on 127.0.0.1, so it needs no network.
"""

import asyncio
import io
import json
import os
import socket
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FAKE = "fake-client-token-" + "x" * 40
NAME = "ClientTokenFetchProvider"

# Before any OPAL import: OPAL reads these settings from the environment when its config modules load.
os.environ["OPAL_CLIENT_TOKEN"] = FAKE
os.environ["OPAL_FETCH_PROVIDER_MODULES"] = "opal_common.fetcher.providers,client_token_fetch_provider"
os.environ["OPAL_DATA_UPDATER_CONN_RETRY"] = json.dumps({"wait_strategy": "fixed", "wait_time": 0, "attempts": 1})
os.environ["OPAL_FETCHING_CALLBACK_TIMEOUT"] = "3"
os.environ["OPAL_LOG_LEVEL"] = "CRITICAL"

from loguru import logger  # noqa: E402
from opal_client.config import opal_client_config  # noqa: E402
from opal_client.data.fetcher import DataFetcher  # noqa: E402
from opal_common.config import opal_common_config  # noqa: E402
from opal_common.fetcher.events import FetchEvent  # noqa: E402
from opal_common.fetcher.fetcher_register import FetcherRegister  # noqa: E402
from opal_common.logger import configure_logs  # noqa: E402
from tenacity import stop_after_attempt  # noqa: E402

from client_token_fetch_provider import ClientTokenFetchProvider  # noqa: E402

# As opal-client does at start: stdlib logging (OPAL's fetch worker) goes to loguru. This sink keeps every
# record of the run, with the variable values loguru adds when diagnose is on (OPAL's default).
configure_logs()
SINK = io.StringIO()
logger.add(SINK, level=0, diagnose=True, backtrace=True, colorize=False)

SEEN = {}  # request path -> the Authorization header of each request to it (None when absent)


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        SEEN.setdefault(self.path, []).append(self.headers.get("Authorization"))
        if self.path == "/fail":
            self.send_response(503)
            self.end_headers()
            return
        body = b'{"ok": true}'
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


SERVER = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
PORT = SERVER.server_address[1]
BASE = f"http://127.0.0.1:{PORT}"
threading.Thread(target=SERVER.serve_forever, daemon=True).start()


def closed_port_url():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return f"http://127.0.0.1:{port}/closed"


def set_origins(*origins):
    os.environ["OPAL_CLIENT_TOKEN_FETCH_ORIGINS"] = ",".join(origins)


def before_leak(text):
    i = text.find(FAKE)
    return text[max(0, i - 400) : i] + "<FAKE>"


async def direct_fetch(url):
    """One fetch through the provider alone, the way OPAL's fetch worker runs it."""
    provider = ClientTokenFetchProvider(FetchEvent(url=url, fetcher=NAME, config={"fetcher": NAME}))
    provider.set_retry_config({"stop": stop_after_attempt(1), "reraise": True})
    async with provider:
        data = await provider.process(await provider.fetch())
    return data, provider


async def test_allowed_origin_gets_the_client_token():
    set_origins(BASE)
    data, provider = await direct_fetch(BASE + "/allowed")
    assert data == {"ok": True}, data
    assert SEEN.get("/allowed") == [f"Bearer {FAKE}"], "the server did not get the client token"
    assert FAKE not in repr(provider._event), "the token was written into the event config"


async def test_other_origin_gets_no_token():
    set_origins(BASE)
    data, _ = await direct_fetch(f"http://localhost:{PORT}/other")
    assert data == {"ok": True}, data
    assert SEEN.get("/other") == [None], "the token went to an origin that is not allowed"


async def test_no_client_token_sends_no_header():
    set_origins(BASE)
    saved = opal_client_config.CLIENT_TOKEN
    opal_client_config.CLIENT_TOKEN = ""
    try:
        data, _ = await direct_fetch(BASE + "/notoken")
    finally:
        opal_client_config.CLIENT_TOKEN = saved
    assert data == {"ok": True}, data
    assert SEEN.get("/notoken") == [None], "an Authorization header was sent without a client token"


def test_opal_loads_the_provider():
    loaded = FetcherRegister()._config
    assert NAME in loaded, sorted(loaded)


async def test_data_fetcher_end_to_end():
    set_origins(BASE)
    config = {"fetcher": NAME}
    async with DataFetcher() as fetcher:
        results = await fetcher.handle_urls([(BASE + "/e2e", config, None)])
    assert [r[2] for r in results] == [{"ok": True}], results
    assert SEEN.get("/e2e") == [f"Bearer {FAKE}"], "the OPAL client did not send its token"
    assert FAKE not in repr(config), "the token was written into the entry config"


async def test_failed_fetch_trace_has_no_token():
    closed = closed_port_url()
    set_origins(BASE, closed.rsplit("/", 1)[0])
    urls = [BASE + "/fail", closed]
    async with DataFetcher() as fetcher:
        results = await fetcher.handle_urls([(url, {"fetcher": NAME}, None) for url in urls])
    for url, _, error in results:
        try:
            raise error
        except BaseException:
            logger.exception("fetch through DataFetcher failed: {}", url)
    for url in urls:
        try:
            await direct_fetch(url)
        except Exception:
            logger.exception("direct fetch failed: {}", url)
        else:
            raise AssertionError(f"{url} did not fail")
    assert SEEN.get("/fail") == [f"Bearer {FAKE}"] * 2, "the failing fetches carried no token: the check proves nothing"
    text = SINK.getvalue()
    assert text.count("Failed to process fetch event") == 2, "OPAL's fetch worker traceback was not captured"
    assert FAKE not in text, "client token in the logs, after: " + before_leak(text)


TESTS = [
    test_allowed_origin_gets_the_client_token,
    test_other_origin_gets_no_token,
    test_no_client_token_sends_no_header,
    test_opal_loads_the_provider,
    test_data_fetcher_end_to_end,
    test_failed_fetch_trace_has_no_token,
]


def main():
    print(f"http client: {opal_common_config.HTTP_FETCHER_PROVIDER_CLIENT}")
    for test in TESTS:
        try:
            result = test()
            if asyncio.iscoroutine(result):
                asyncio.run(result)
        except Exception as err:
            print(f"FAIL {test.__name__}: {type(err).__name__}: {err}")
            return 1
        print(f"PASS {test.__name__}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
