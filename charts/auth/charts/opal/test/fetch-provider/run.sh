#!/bin/sh
# Runs test_client_token_fetch_provider.py in the real opal-client image, once per HTTP client OPAL can
# use for data fetches. No network: the test serves its own endpoint on 127.0.0.1.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
for c in aiohttp httpx; do
  "${CONTAINER_RUNTIME:-podman}" run --rm --network none \
    -e PYTHONPATH=/opt/opal/fetch-providers \
    -e OPAL_HTTP_FETCHER_PROVIDER_CLIENT="$c" \
    -v "$here/../../files:/opt/opal/fetch-providers:ro" \
    -v "$here:/t:ro" \
    --entrypoint python \
    docker.io/permitio/opal-client:"${OPAL_CLIENT_TAG:-0.7.12}" \
    /t/test_client_token_fetch_provider.py
done
