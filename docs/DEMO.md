# Running a public demo

Notes for putting Monday Rush on a small server. I have not deployed it anywhere. The reset script
and the reviewer grants below were tried on a local Docker stack; the proxy, firewall and
scheduler examples were not.

## The machine

| | Measured locally | Suggested |
|---|---|---|
| Memory | 409 MiB for IRIS right after start, 843 MiB after the unit tests, 955 MiB for the one-container setup running verify, inside a Docker VM with 4.8 GiB | 4 GB, 4 vCPU |
| Disk | the app image 5.0 GB (the SCO image under it is 3.94 GB), two 49 MB stand-in images | 30 GB, since journals grow |
| Software | tested with Docker 28.1.1 on Windows and in WSL2 Ubuntu | Linux x86-64, Docker with Compose; `bash`, `curl` and Python 3 for the scripts |

The install and the bash scripts ran in WSL2 Ubuntu, not on a separate Linux machine, so try the
install there before announcing anything.

## One container

The image can run the weather feed and the WhatsApp stand-in inside itself (standard library Python,
started by `docker/start.sh`), so a host needs a single container:

```
docker build -t monday-rush .
docker run -d --name monday-rush -p 127.0.0.1:52773:52773 -e EMBED_FEEDS=1 monday-rush
```

It answered the page and passed `verify.sh` in this form (WhatsApp checks included, with the chat page
published on port 8080 for that run). The reset scripts need `docker compose exec`; for a container
started like this run the reset call directly:
`printf 'set sc=##class(MondayRush.Demo).Reset()
halt
' | docker exec -i monday-rush iris session IRIS -U SC`.

## Guided tour for visitors

Send visitors to `/monday-rush/?tour=1`, or tell them to press **Tour** in the header: nine steps, about
three minutes, over the real page. It only looks; it presses nothing and saves nothing.

## Why no order is blocked

On the default data the store order desk shows 0 blocked, and putting lots on hold does not change
that: the open deliveries alone cover every open store order. Holding lots, or asking what happens
if a supplier is late, moves orders from "ships now" to "ships when a delivery arrives". The
**Blocked** button is there for data where stock and open deliveries together fall short.

## WhatsApp on a shared demo

Leave the channel `off`, and do not forward `/monday-rush-whatsapp` through the proxy: the stand-in
secret is public, so in mock mode anyone reaching that path can answer as Sam. The reset script
switches the channel off.

## Ports

| Port | What | Open to the internet |
|---|---|---|
| 443 | the reverse proxy | yes |
| 52773 | IRIS web server: page, REST, portals | no |
| 1973 | IRIS superserver | no |
| 3000 | Workbench, optional, already local only | no, leave it off for a demo |
| 8088 | Superset report, optional, already local only | no |
| 8089 | WhatsApp stand-in chat, already local only | no |

Compose publishes 52773 and 1973 on every interface, and Docker's own firewall rules get around
`ufw`. On the server, change the two `ports` lines in `docker-compose.yml` to
`"127.0.0.1:52773:52773"` and `"127.0.0.1:1973:1972"`, then check from another machine that both are
closed. A cloud firewall that only allows 443 and SSH is a good second layer.

## HTTPS with a reverse proxy

With [Caddy](https://caddyserver.com/) on the same machine, this `Caddyfile` gets a certificate on
its own and passes through the Monday page only:

```
demo.example.org {
    @page path /monday-rush /monday-rush/*
    handle @page {
        reverse_proxy 127.0.0.1:52773
    }
    handle {
        respond 404
    }
}
```

This leaves `/csp/sys` (Management Portal), `/api/atelier` (SQL and code) and `/api/SC` (SCO's own
API) unreachable from outside, which matters more than anything else here. The Analytics link on
the page then answers 404. To offer the dashboard too you would also have to pass `/csp/sc/*` and
the static files it loads. I would not: a Portal session holds a licence unit, see below.

After the first start, change the `superuser` password and the other default passwords. They live in
the container, so `down -v` brings the defaults back. The image's health check signs in as
`superuser` / `SYS` (see `HEALTHCHECK` in the `Dockerfile`), so change it too. The scripts read
`SCO_USER` and `SCO_PASSWORD` from the environment.

## A read-only reviewer login

Visitors should not get `superuser`. The Monday page can work with a separate user. I tested a
temporary user holding one role with exactly this:

- database resource `%DB_SC:R` (read, not write);
- `GRANT SELECT ON SCHEMA SC_Data`;
- `GRANT SELECT ON SC_Core_Analytics_KPI.KpiDefinition`, for the KPI thresholds. Without it the
  KPI strip says "unknown" and nothing reports an error.

Create the role and the user in the Management Portal, then run the two grants in namespace `SC`.

Result: the page file and the `settings`, `lots/next`, `suppliers/performance`, `kpis/summary`,
`readiness`, `actions`, `weather/latest` and `briefing` reads answered 200. A `POST /settings` was
refused because the database is read only. The reviewer's KPI strip matched the administrator's.

What is still missing:

- A refused write answers 500 with a generic message, where it should answer 403.
- The page does not know who is signed in, so the save, storm and decision buttons stay visible
  and fail when pressed.
- `GET /health` answers 500 for this user. The page does not call it, but `verify` does.
- Only the `POST /settings` write was tried. The other writes go to the same read-only database.
- The Analytics dashboard was not tried with this user.
- Nothing limits this user to `/monday-rush` inside IRIS. The proxy rule above does that.

If visitors should be able to try the buttons, give them a normal demo login that can write, keep
the proxy rule, and rely on the nightly reset.

## Nightly reset

`scripts/demo-reset.ps1` and `scripts/demo-reset.sh` run on the server itself (they use
`docker compose exec`) and need an account that can write. They:

1. restore `asOf` 2026-12-11, 21 days, `riskAdjusted` and the other planning defaults;
2. remove all decisions;
3. end any storm, go back to replay weather (the recorded week) and delete storm and live readings;
4. release every quality hold and delete the "reviewed" snapshots;
5. delete this app's action and humidity issues, including the notes visitors typed, and create
   them again from the clean state;
6. read settings, actions, holds and weather back over REST, and exit 1 if they are not the defaults
   (no decisions, no holds, no snapshots, the recorded weather source).

In a local test both scripts took about 30 s. Linux, `crontab -e`, 03:30 every night:

```
30 3 * * * cd /srv/monday-rush && bash scripts/demo-reset.sh >> /var/log/monday-rush-reset.log 2>&1
```

Windows:

```powershell
schtasks /Create /SC DAILY /ST 03:30 /TN MondayRushReset /TR "powershell -ExecutionPolicy Bypass -File C:\monday-rush\scripts\demo-reset.ps1"
```

## Risks

- **8 concurrent users on the Community Edition key.** The installed key reports 8 licence units.
  While testing I got `<LICENSE LIMIT EXCEEDED>` after opening the Analytics User Portal several
  times from a script that never signed out, and then even a class compile failed. Restarting the
  `sco` container cleared it. A few visitors who leave portal tabs open can do the same. Nothing in
  this project queues or limits sessions, and I have not load tested the page.
- **Settings are shared by all visitors.** One person's change is what everybody sees.

| A visitor with a writing login can | Others see | Reset repairs it |
|---|---|---|
| change `asOf` or the day limit | different numbers, and cubes rebuild (a date change is answered at once and the new figures are ready in 3 to 5 s) | yes |
| switch the planning mode | different plan and actions | yes |
| start a storm, or switch to live weather | humidity alerts, or today's real weather | yes |
| press Mark as reviewed (the last ten snapshots are kept) | a different "What changed" panel | yes, snapshots are deleted |
| put lots on quality hold | fewer packable baskets, and the next lot skips them | yes, all holds are released |
| approve, dismiss or snooze actions | actions move or disappear | yes |
| type a note on a decision (API only, up to 300 characters) | their text inside an SCO issue | yes, the issue is deleted and made again |
| repeat slow requests, such as date changes | a slow demo for everyone | no, this needs a rate limit at the proxy |

- Until the next reset the damage stays. Run the script by hand if the demo looks wrong.
- With `superuser`, or with `/csp/sys` or `/api` reachable, a visitor can change code, users and
  data. The reset does **not** repair that. Reinstall from scratch.
- The reset removes the analysis records of this app's issues, but not SCO's logs, message history
  or IRIS journals. Watch the free disk space.
- Replay weather comes from the `weather-feed` container (13 MiB of memory, a 49 MB image). While
  it is stopped, replay gives no new readings and the page shows the error text.
- Basic auth sends the password on every request, so use HTTPS only.
- The data is the contest sample. Do not load real data into a public demo.
