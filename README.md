# Firecrawl on Railway

Run [Firecrawl](https://github.com/firecrawl/firecrawl), the open-source web scraper API, on Railway: an Apify and Scrapy alternative that turns any website into clean markdown for LLMs. Scrape a page, crawl a site or map its links through the same API and SDKs as Firecrawl's cloud, with no per-page credits.

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/firecrawl-or-self-hosted-web-scraper-api?utm_medium=integration&utm_source=template&utm_campaign=firecrawl)

## What you get

- Firecrawl's official API image, pinned to a tested production build.
- A generated API key from the first boot. Self-hosted Firecrawl has no auth of its own, so a small gate in front of it turns away every request without the key.
- Playwright with headless Chromium for pages that need JavaScript, built from the same Firecrawl commit.
- Postgres for the job queue, with the `pg_cron` cleanup jobs Firecrawl expects, plus Redis and RabbitMQ. All on the private network; only the API has a public domain.
- Daily checks for new Firecrawl builds. Each one is built and smoke-tested before it reaches you.

## After deploying

1. Copy `FIRECRAWL_API_KEY` from the Firecrawl service's **Variables** tab.
2. Point any Firecrawl SDK at your domain:

   ```python
   from firecrawl import Firecrawl

   app = Firecrawl(api_key="fc-...", api_url="https://<your-domain>")
   print(app.scrape("https://example.com", formats=["markdown"]).markdown)
   ```

   Or call the API directly:

   ```bash
   curl https://<your-domain>/v2/scrape \
     -H "Authorization: Bearer $FIRECRAWL_API_KEY" \
     -H "Content-Type: application/json" \
     -d '{"url": "https://example.com"}'
   ```

3. To watch jobs, open `https://<your-domain>/admin/<BULL_AUTH_KEY>/queues`.

Scrape, crawl, map and batch scrape work as they are. JSON extraction, summaries and `/extract` need an LLM: set `OPENAI_API_KEY`, or `OPENAI_BASE_URL` for any OpenAI-compatible API.

## Variables

The Firecrawl service:

| Variable | Default | Purpose |
|---|---|---|
| `FIRECRAWL_API_KEY` | generated | API key. Send it as `Authorization: Bearer <key>` |
| `BULL_AUTH_KEY` | generated | Opens the queue dashboard at `/admin/<key>/queues` |
| `OPENAI_API_KEY` | empty | Optional. Turns on JSON extraction, summaries and `/extract` |
| `NUQ_DATABASE_URL`, `NUQ_DATABASE_URL_LISTEN` | Postgres service | Job queue database |
| `REDIS_URL`, `REDIS_RATE_LIMIT_URL` | Redis service | Crawl state, queues and rate limits |
| `NUQ_RABBITMQ_URL` | RabbitMQ service | Extract job queue |
| `PLAYWRIGHT_MICROSERVICE_URL` | Playwright service | Headless browser |

Firecrawl reads more settings from upstream's [self-hosting guide](https://github.com/firecrawl/firecrawl/blob/main/SELF_HOST.md). Add them to the Firecrawl service if you need them: `PROXY_SERVER`, `PROXY_USERNAME` and `PROXY_PASSWORD` for a scraping proxy, `SEARXNG_ENDPOINT` for search through your own SearXNG, `OPENAI_BASE_URL` and `MODEL_NAME` for another LLM, and `NUM_WORKERS_PER_QUEUE`, `CRAWL_CONCURRENT_REQUESTS`, `MAX_CONCURRENT_JOBS` and `BROWSER_POOL_SIZE` to change how much runs at once. The Dockerfile sets upstream's defaults.

To change the API key, edit `FIRECRAWL_API_KEY` and redeploy. The old key stops working.

## How the API key works

Firecrawl's API runs on `localhost` inside the container. `gate.mjs` listens on the public port, checks the `Authorization` header and forwards requests that carry the key, including WebSocket crawl streams. Without it the answer is `401`. Three paths stay open: `/` and `/health/*` for Railway's healthcheck, and `/admin/*`, which Firecrawl guards with `BULL_AUTH_KEY`. If `FIRECRAWL_API_KEY` is missing or shorter than 16 characters, the service refuses to start rather than run an open API.

## Storage

- Postgres holds the job queue on its volume. Firecrawl cleans out finished jobs on a schedule.
- Redis keeps crawl status and results on its volume, so a finished crawl can still be read after a restart, until Firecrawl's own expiry removes it.
- RabbitMQ and the Firecrawl and Playwright services keep nothing on disk.

## Limits

- Self-hosted Firecrawl has no access to Fire-engine, Firecrawl's paid service for getting past bot blocking. Sites that block scrapers may fail; a proxy helps. Page actions (click, scroll, wait) also need Fire-engine and return an error here.
- Firecrawl blocks requests to private addresses, so it can't scrape other services on your Railway network.
- The queue schema (`nuq.sql`) is applied once, when the Postgres volume is new. Upstream works the same way.

## Updates

Firecrawl publishes an image for every commit and tags the builds it ships to its own production. GitHub releases are rare and have no image, so the template follows those production builds. A GitHub Action checks for a new one every day, builds it, and runs the smoke test (`scripts/smoke-test.sh`). Only builds that pass reach `main`. Failures open an issue instead.

When a bump lands, Railway shows an **update available** notice in your project. Updates are opt-in: apply them when it suits you. Your volumes are kept.

## Local testing

`scripts/smoke-test.sh` builds the images and starts the stack from `docker-compose.yml`. It checks that the API refuses requests without the key or with a wrong one, that a scrape works and goes through the Playwright browser, that a crawl finishes, that the queue database has its cleanup jobs, and that a finished crawl survives a restart.

## License

The files in this repository are MIT licensed. Firecrawl is [AGPL-3.0](https://github.com/firecrawl/firecrawl/blob/main/LICENSE), made by [Firecrawl](https://firecrawl.dev). The template runs the official image unmodified.
