# Recorded weather

One real week of hourly weather in five US cities, used by the `weather-feed` container (and the
feed embedded in the one-container demo) when replay plays the `recorded` source. It is the
default. The made-up series in `../weather-replay.csv` is still there as the `synthetic` source.

**The locations are synthetic. Only the weather is real.** The warehouse (`LOC-WARE-001`) and the
supplier sites belong to the contest's made-up business data. Each one is paired, in
`locations.csv`, with a real city whose weather stands in for it. Nobody measured the weather
inside a warehouse in Harrisburg.

## Source and credit

Weather data by [Open-Meteo.com](https://open-meteo.com/), from its historical weather API
(`archive-api.open-meteo.com/v1/archive`), downloaded on 11 December 2026. Open-Meteo offers this
data under the [Creative Commons Attribution 4.0 International licence](https://creativecommons.org/licenses/by/4.0/)
(CC BY 4.0); its documentation says the archive is based on reanalysis data (ERA5). The files here
are cut from the download without changing a value; only the layout was changed (see below). No one
at Open-Meteo has seen or endorsed this project.

Zippenfenig, P. (2023). Open-Meteo.com Weather API [Computer software]. Zenodo.
https://doi.org/10.5281/ZENODO.7970649

Contains modified Copernicus Climate Change Service information 2022 (the line Open-Meteo's
documentation suggests for the ERA5 data). Neither the European Commission nor ECMWF is
responsible for any use that may be made of the information it contains.

The free Open-Meteo API is for non-commercial use. This project is a demo and the data was fetched
once. The app does not call the archive; only `live` mode calls the forecast API.

## Files

| File | What it holds |
|---|---|
| `recorded-week.csv` | 840 rows: 5 sites times 168 hours, Monday 16 November 2026 00:00 to Sunday 22 November 2026 23:00, UTC |
| `locations.csv` | site id, the site's coordinates in the contest data, the city and the grid point Open-Meteo answered with |

`recorded-week.csv` columns: `locationId`, `time` (`YYYY-MM-DD HH:MM:SS`, UTC, on the hour),
`relativeHumidity` (whole percent, `relative_humidity_2m`), `temperatureC` (degrees Celsius,
`temperature_2m`, one decimal). Both are values for 2 m above ground, as Open-Meteo provides them.

| Site | City |
|---|---|
| `LOC-WARE-001` | Harrisburg, PA |
| `SUP-0002` | Pittsburgh, PA |
| `SUP-0003` | Burlington, VT |
| `SUP-0005` | Omaha, NE |
| `SUP-0006` | Columbus, OH |

(The other two supplier sites, Hershey and Fresno, are not mapped. The app reads only
warehouses; the other sites are in the file so the feed can answer for them.)

## Why this week

Real Harrisburg is humid on most November mornings, so the week was picked for two things: Friday
20 November at 08:00 is 70 %, below the 75 % warning, and Tuesday 17 November at 08:00 is 92 %,
a clear spike above the 85 % critical level. The humidity in the contest data's warehouse is
therefore calm on the default date and critical a few days later.

## How it is played

The feed plays the week as the week of Monday 7 December 2026 and repeats it every week, so every
date has a reading: `asOf` 2026-12-11 (Friday) shows the recorded Friday 20 November, and
`asOf` 2026-12-08 (Tuesday) shows the spike. `asOf` is a snapshot date and replay time is 08:00 on
it, with the seven days before it as history.

Choose the source with `POST /monday-rush/weather/mode {"source":"synthetic"}` or
`{"source":"recorded"}`. The credit line is returned by `GET /monday-rush/weather/latest` while the
recorded source is in use and shown on the Monday page.
