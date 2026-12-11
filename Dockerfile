# Monday Rush on SCO Community Edition, with the contest data, the app and its setup already
# inside the image. docker compose up -d --build --wait is the whole install.
#
#   --build-arg SCENARIO=frost-week   adds a folder of data/scenarios on top of the contest data
#   --build-arg ASOF=2026-12-11       the date the plan counts from
#   --build-arg IPM_VERSION=0.10.11   the IPM client (zpm) installed into the image
#
# Why one image: SCO keeps its database inside the image (/usr/irissys/mgr/sc/data), so IRIS can be
# started in a RUN step, loaded, and stopped again, and everything lands in the image layers.
# Nothing is mounted at run time, so there are no file permission or uid problems.

# --- stage 1: the contest CSV files. Cached until the pinned commit or a checksum changes.
FROM python:3.12-alpine AS data
ARG SCENARIO=""
WORKDIR /src
COPY docker/prepare-data.py docker/
COPY scripts/common.sh scripts/dataset.sha256 scripts/
COPY data/scenarios data/scenarios
RUN SCENARIO="$SCENARIO" python docker/prepare-data.py /stage

# --- stages 2 and 3: the two small stand-ins, with their files inside so nothing is mounted
FROM python:3.12-alpine AS weather-feed
COPY tools/weather-feed/feed.py /feed/feed.py
COPY data/weather-replay.csv /data/weather-replay.csv
COPY data/weather /data/weather
USER 65534:65534
CMD ["python", "-u", "/feed/feed.py"]

FROM python:3.12-alpine AS whatsapp-mock
COPY tools/whatsapp-mock/mock.py /mock/mock.py
USER 65534:65534
CMD ["python", "-u", "/mock/mock.py"]

# --- stage 4 (the default): the SCO image, pinned
FROM containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3 AS sco
ARG SCENARIO=""
ARG ASOF=2026-12-11
# the package manager client that the image installs, so zpm works in the running container
ARG IPM_VERSION=0.10.11
ENV EMBED_FEEDS=0

USER root
# /external/app is where the scripts expect the source (test.sh compiles from there)
RUN mkdir -p /external/app /opt/monday-rush && chown -R irisowner:irisowner /external /opt/monday-rush
USER irisowner

COPY --chown=irisowner:irisowner src /external/app/src
COPY --chown=irisowner:irisowner tests /external/app/tests
COPY --chown=irisowner:irisowner web /external/app/web
# the API description is kept in docs/ and served by the app as /monday-rush/openapi.yaml
COPY --chown=irisowner:irisowner docs/openapi.yaml /external/app/web/openapi.yaml
# the Embedded Python module: mgr/python is on IRIS's Python path, so "import mondayrush" works
COPY --chown=irisowner:irisowner python/mondayrush /usr/irissys/mgr/python/mondayrush
COPY --chown=irisowner:irisowner kpi /opt/monday-rush/kpi
COPY --chown=irisowner:irisowner scripts/weather-object.json /opt/monday-rush/
COPY --chown=irisowner:irisowner data/weather-replay.csv /opt/monday-rush/
COPY --chown=irisowner:irisowner data/weather /opt/monday-rush/weather
COPY --chown=irisowner:irisowner tools/weather-feed/feed.py /opt/monday-rush/feed/
COPY --chown=irisowner:irisowner tools/whatsapp-mock/mock.py /opt/monday-rush/mock/
COPY --chown=irisowner:irisowner docker/build-app.sh docker/start.sh /opt/monday-rush/
# the web server of IRIS reads this file, which ships empty. See the comments inside
COPY --chown=irisowner:irisowner docker/httpd-local.conf /usr/irissys/httpd/conf/httpd-local.conf

# Everything that never changes, in one RUN so the database files are only copied into one
# layer. The CSV files are mounted from stage 1 and not kept in the image.
RUN --mount=type=bind,from=data,source=/stage,target=/stage \
    sed -i 's/\r$//' /opt/monday-rush/*.sh && \
    SCENARIO="$SCENARIO" ASOF="$ASOF" IPM_VERSION="$IPM_VERSION" bash /opt/monday-rush/build-app.sh

# Every start: tidy the ready flag first, then the short start-up steps once IRIS is up.
# The flag is what the health check waits for, so "up --wait" returns when the app really answers.
ENTRYPOINT ["/tini", "--", "/iris-main", \
    "--before", "rm -f /tmp/monday-rush-ready", \
    "--after", "bash /opt/monday-rush/start.sh"]

HEALTHCHECK --interval=5s --timeout=10s --start-period=20s --retries=60 \
    CMD test -f /tmp/monday-rush-ready && \
        curl -fsS -o /dev/null -u superuser:SYS http://localhost:52773/monday-rush/ && \
        curl -fsS -o /dev/null -u superuser:SYS http://localhost:52773/monday-rush/settings
