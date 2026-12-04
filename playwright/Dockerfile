# Firecrawl's Playwright service: the headless Chromium the API uses for pages
# that need JavaScript. Built from upstream source at the same commit as the API
# image (see ../Dockerfile), following upstream's apps/playwright-service-ts/Dockerfile.
# It has no public domain; the API reaches it over Railway's private network.
FROM node:22-bookworm-slim

ARG FIRECRAWL_SHA=8b511dfc7e84b7eb7b43631c3a723fd78bb72381

RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /usr/src/app
RUN curl -fsSL "https://codeload.github.com/firecrawl/firecrawl/tar.gz/${FIRECRAWL_SHA}" \
      | tar -xz --strip-components=3 "firecrawl-${FIRECRAWL_SHA}/apps/playwright-service-ts" \
    && echo "$FIRECRAWL_SHA" > .firecrawl-sha

ENV PNPM_HOME=/pnpm \
    PATH=/pnpm:$PATH \
    CI=true \
    PLAYWRIGHT_BROWSERS_PATH=/usr/local/share/playwright

# corepack reads the pnpm version from package.json's packageManager field.
RUN corepack enable \
    && pnpm install --frozen-lockfile \
    && pnpm exec playwright install chromium --with-deps \
    && pnpm run build \
    && rm -rf /var/lib/apt/lists/* \
    && chown -R node:node /usr/src/app \
    && chmod -R a+rX /usr/local/share/playwright

# The API's PLAYWRIGHT_MICROSERVICE_URL points at port 3000. The port is fixed
# here because Railway sets PORT for every service.
ENV MAX_CONCURRENT_PAGES=10
USER node
EXPOSE 3000
CMD ["sh", "-c", "PORT=3000 exec node dist/api.js"]
