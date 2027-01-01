# Firecrawl API for Railway.
# Runs the official image, pinned to a production build, behind a small API-key
# gate (gate.mjs). Self-hosted Firecrawl has no auth of its own.
#
# playwright/Dockerfile and postgres/Dockerfile pin the same upstream commit as
# FIRECRAWL_SHA. The image records its commit in FIRECRAWL_BUILD_SHA, and the
# smoke test fails if the two drift apart. scripts/update-versions.sh bumps all three.
ARG FIRECRAWL_VERSION=2.11.1001
FROM ghcr.io/firecrawl/firecrawl:${FIRECRAWL_VERSION}

ARG FIRECRAWL_VERSION
COPY --chmod=755 gate.mjs /opt/railway/gate.mjs

# PORT is the public port the gate listens on. Firecrawl's API listens on
# FIRECRAWL_INTERNAL_PORT on localhost only. The rest are upstream's
# docker-compose defaults, sized for one Railway service.
ENV PORT=8080 \
    FIRECRAWL_INTERNAL_PORT=3002 \
    FIRECRAWL_VERSION=${FIRECRAWL_VERSION} \
    ENV=local \
    USE_DB_AUTHENTICATION=false \
    BULL_AUTH_KEY_PATH_ROUTES=true \
    NUM_WORKERS_PER_QUEUE=8 \
    CRAWL_CONCURRENT_REQUESTS=10 \
    MAX_CONCURRENT_JOBS=5 \
    BROWSER_POOL_SIZE=5 \
    HARNESS_STARTUP_TIMEOUT_MS=60000

USER node
EXPOSE 8080
CMD ["node", "/opt/railway/gate.mjs"]
