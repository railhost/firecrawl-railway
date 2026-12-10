# Firecrawl's job queue database (NuQ): Postgres with pg_cron and upstream's
# nuq.sql, following upstream's apps/nuq-postgres/Dockerfile. Railway's stock
# Postgres image can't be used: NuQ's cleanup jobs need pg_cron preloaded.
#
# nuq.sql runs once, when the volume is empty. FIRECRAWL_SHA matches the API
# image (see ../Dockerfile).
FROM postgres:17-trixie

ARG FIRECRAWL_SHA=618cd4d5bcbe58d4cb26caa0687b66fd63253041

RUN apt-get update \
    && apt-get install -y --no-install-recommends "postgresql-${PG_MAJOR}-cron" \
    && rm -rf /var/lib/apt/lists/*

# pg_cron must be preloaded from the first start, and it only runs jobs in the
# "postgres" database, so the template uses that database.
RUN conf="/usr/share/postgresql/${PG_MAJOR}/postgresql.conf.sample" \
    && sed -ri "s/^#?shared_preload_libraries\s*=.*/shared_preload_libraries = 'pg_cron'/" "$conf" \
    && printf "\ncron.database_name = 'postgres'\n" >> "$conf"

ADD "https://raw.githubusercontent.com/firecrawl/firecrawl/${FIRECRAWL_SHA}/apps/nuq-postgres/nuq.sql" \
    /docker-entrypoint-initdb.d/010-nuq.sql
RUN chmod 644 /docker-entrypoint-initdb.d/010-nuq.sql

# Railway mounts the volume at /var/lib/postgresql/data with a lost+found
# folder in it, so the data lives one level down.
ENV POSTGRES_USER=postgres \
    POSTGRES_DB=postgres \
    PGDATA=/var/lib/postgresql/data/pgdata
