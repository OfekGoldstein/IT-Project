# Formula 1 Circuit Weather: Forecast vs. Measured (`IT-Project`)

**Authors:** Ofek Goldstein, Noa Fingerman  
**Repository:** https://github.com/OfekGoldstein/IT-Project/tree/main

---

## 1. What is collected and why

This project collects live weather forecasts from the **Open-Meteo Forecast API** and pairs them with post-session trackside measurements and timing data from the **OpenF1 API** across the final three weekends of the 2026 Formula 1 season:

* **Las Vegas Strip Circuit** (19–21 Nov 2026)
* **Lusail International Circuit, Qatar** (27–29 Nov 2026)
* **Yas Marina Circuit, Abu Dhabi** (4–6 Dec 2026)

Open-Meteo's live Forecast API serves only the newest forecast; each new model run replaces the previous one. (Open-Meteo also offers archive endpoints with their own coverage.) We store the exact response the live API gave at every collection time, so the dataset records how the forecast for a given hour changed as that hour approached, from `0` to `144` hours ahead. This allows us to study two research questions:

1. How well do hourly weather forecasts issued days ahead match the conditions measured at the circuit during Formula 1 sessions, and how does forecast error grow with lead time (`0–144` hours)?
2. How do measured track temperature and wind relate to lap pace and tyre age at the circuit level?

**Scope limitation:** All three circuits are in desert climates, not in temperate European or humid tropical regions, so conclusions apply to dry desert conditions. We took four manual samples on 16–19 Nov 2026 and collected automatically on the course server from 19 Nov 19:20 UTC until 9 Dec 13:15 UTC, when we stopped it because the season had ended and further runs would only collect data without a measured counterpart. All 15 weekend sessions were measured by OpenF1 (OpenF1 lists no session after the 6 Dec race, so nothing from the 8 Dec Abu Dhabi post-season test is in the data). Measured air temperatures were `11.6–15.3 °C` in Las Vegas, `22.0–26.7 °C` in Lusail and `24.8–28.5 °C` in Yas Marina. Only Las Vegas Practice 1 was clearly wet (rain flag in `36` of `84` weather records, only `20` laps driven); one Yas Marina Practice 2 record has rain and every other session was dry.

---

## 2. Schema

All timestamps across file paths, raw JSON payloads, and normalized tables are in **UTC**. Full column definitions, units, and source mappings are documented in [`SOURCE.md`](SOURCE.md).

### Raw layer (`raw/YYYY-mm-dd/HHMM.json`)

Each run of `bin/collect.sh` writes one JSON file with six top-level keys:

* `open_meteo`: a JSON array of three objects, one per circuit, in request order (Las Vegas, Lusail, Yas Marina; circuit names are not stored in the file). Each object holds a 7-day hourly forecast (`168` hourly values starting at `00:00` UTC of the collection day) for `temperature_2m`, `precipitation_probability`, `precipitation`, `wind_speed_10m` and `wind_direction_10m`, plus a `current` block (the model's estimate for the moment of the call).
* `openf1_session`: metadata from `/v1/sessions?session_key=latest`, or `null` if the request returned no usable data.
* `openf1_stored_session_key`: the `session_key` whose data is stored in this file, otherwise `null`.
* `openf1_weather`, `openf1_laps`, `openf1_stints`: trackside weather, driver lap durations, and tyre stint records of that session, or `null` when no session is stored in this file.

The first four files (16–19 Nov 2026) are manual samples. The first three store a single Las Vegas Open-Meteo object at the root of the file; the fourth (19 Nov, 07:26 UTC) was produced by a manual run of `collect.sh` and already uses the format above, as do all later files. `normalise.sh` handles both.

### Normalized layer (`data/dataset.csv`)

`bin/normalise.sh` aggregates all files in `raw/` into a single idempotent CSV table with one row per collection, circuit and target hour, identified by `(sample_timestamp_utc, circuit_name, valid_time_utc)`, for lead times `0, 24, 48, 72, 96, 120, 144` hours, left-joined on `(circuit_name, valid_time_utc)` with hourly aggregated OpenF1 track weather, median lap duration, dominant tyre compound, and average tyre age (`NA` outside official F1 session hours). The full column list (names, content, units) and the source-to-column mapping are in [`SOURCE.md`](SOURCE.md), sections iii and v.

---

## 3. How to run the project

All scripts under `bin/` are executed from the repository root with no command-line arguments and exit with status `0` on success.

### Repository layout

```text
IT-Project/
├── README.md                  this file
├── SOURCE.md                  data sources, limits and the full schema of data/dataset.csv
├── PAIR.md                    who did what, week by week
├── bin/
│   ├── collect.sh             one collection run
│   ├── normalise.sh           builds data/dataset.csv from raw/
│   ├── gaps.sh                lists the scheduled runs that are missing from raw/
│   └── analyse.sh             builds data/findings.json from data/dataset.csv
│                              (build.sh, run.sh follow in later weeks)
├── raw/YYYY-mm-dd/HHMM.json   append-only raw files, one per run (3,268 files, 79.79 MB total)
├── data/                      circuits.csv (circuit lookup), dataset.csv (built by normalise.sh), findings.json (built by analyse.sh)
└── site/                      index.html (planned)
```

The full `data/dataset.csv` schema is documented in [`SOURCE.md`](SOURCE.md).

### Active pipeline stages

* **Data collection (`bin/collect.sh`):** Bash with `curl`, `jq` and GNU `date`. On every run it queries Open-Meteo for the three circuits and asks OpenF1 which session is the latest. Only if that session ended at least 45 minutes ago (OpenF1's free historical tier starts 30 minutes after the end) and no earlier file already stores it, it also downloads `/v1/weather`, `/v1/laps` and `/v1/stints`; otherwise those keys are `null`. Every `curl` call uses `--retry 3 --retry-delay 5`, `--connect-timeout 10`, `--max-time 60` and a project `--user-agent`; each response is saved in `.tmp/` and accepted only if the HTTP status is `200` and the body is non-empty valid JSON. The finished file is checked with `jq` and moved into `raw/` with `mv -n`, so a file appears there only when it is complete and an existing file is never overwritten.
  * **Schedule (all times UTC):** the course server ran it from `cron` from 19 Nov 19:20 until 9 Dec 13:15 (last run): every 5 minutes (`*/5`) in three windows and hourly otherwise.
    * Las Vegas window: 19 Nov 19:20 – 22 Nov 22:00
    * Qatar window: 26 Nov 23:45 – 30 Nov 22:15
    * Abu Dhabi window: 3 Dec 22:05 – 7 Dec 22:15
    * Hourly runs: at minute `:00` until 26 Nov, at minute `:15` from 30 Nov (moved off minute 0, see section 5)
  * **Stopped:** the `cron` entries were commented out on 9 Dec 2026 because the season had ended and no further sessions follow, so no useless data is collected. File names and timestamps are always UTC (`date -u`).
  * **Version note:** every file in `raw/` was written by the version of `collect.sh` before the Homework 6 hardening (retry, timeout, user agent, HTTP 200 check). The hardened version was committed on 9 Dec at 14:09 UTC, after the last run, and has only been tested in a scratch directory.
  * **Manual execution (careful):**
    ```bash
    ./bin/collect.sh
    ```
    Every run writes a new, permanent file into `raw/` (append-only), so test in a scratch clone of the repository, not in the real one.
  * **Getting the data into the repository:** raw files are copied from the course server with `rsync` and committed unchanged.
* **Normalisation (`bin/normalise.sh`):** Bash with `jq`, `sort` and `grep`. Deletes `data/dataset.csv`, then merges every file in `raw/` (both raw formats) into one CSV table with the 16 columns of [`SOURCE.md`](SOURCE.md) section iii and a header row. It first aggregates the 15 stored OpenF1 weekend sessions per circuit and UTC hour (the São Paulo session at `Interlagos` is skipped), then writes one row per collection, circuit and lead time (`0, 24, ..., 144` h) and left-joins the OpenF1 values (`NA` where there was no session). Rows are sorted, so running it twice on the same `raw/` gives the same file.
  ```bash
  bin/normalise.sh
  ```
* **Gap check (`bin/gaps.sh`):** walks through every run the `cron` schedule above should have produced (3,394 runs from 19 Nov 19:20 to 9 Dec 13:15 UTC; the four manual samples are not checked) and prints the date, time and file name of each missing one, then a summary line. On the current `raw/` it reports `130` missing runs. Gaps are only reported, never filled.
  ```bash
  bin/gaps.sh
  ```
* **Analysis (`bin/analyse.sh`):** Bash with `awk` and `jq`. Reads `data/dataset.csv`, keeps only the hours measured by OpenF1 and writes `data/findings.json` with two parts: `forecast_error` (mean absolute error and bias of temperature and wind by lead time, per circuit and for all circuits) and `lap_pace` (correlations per circuit in dry hours, and the measured values of every session hour). Forecasts for the same circuit, hour and lead time are averaged first, so every session hour counts once.
  ```bash
  bin/analyse.sh
  ```

### Planned pipeline stages

* `bin/build.sh` → `site/index.html` and `bin/run.sh`
* `Dockerfile` and `.github/workflows` CI/CD deployment to GitHub Pages

---

## 4. Findings

### Operational findings (collection of 16 Nov – 9 Dec 2026)

Every number below can be reproduced with the commands at the end of this section.

* **Storage:** `raw/` holds `3,268` files and `79.79 MB`, far below the 500 MB course limit (the full-semester projection in `SOURCE.md` was about 115 MB). A full 5-minute day takes `5.9–7.0 MB` and an hourly day `0.4–0.55 MB`. Each OpenF1 session is stored once, in one larger file (`0.05–0.62 MB` for the 15 weekend sessions); `16` files store a session, because the São Paulo race (`0.74 MB`) was the latest session when automated collection started.
* **How fast Open-Meteo forecasts change:** the `current` block updates every 15 minutes (`900 s`). The hourly forecast arrays change much more often than hourly for Las Vegas and less often for the Gulf circuits. Distinct hourly arrays seen on 20–22 Nov at different sampling intervals:

  | Circuit | every 5 min | every 15 min | every 30 min | every 60 min |
  | :--- | ---: | ---: | ---: | ---: |
  | Las Vegas | 205 | 159 (78%) | 103 (50%) | 52 (25%) |
  | Lusail | 56 | 42 (75%) | 36 (64%) | 26 (46%) |
  | Yas Marina | 32 | 29 (91%) | 24 (75%) | 22 (69%) |

  For Las Vegas, 5-minute sampling caught four times as many distinct forecasts as hourly sampling; for the Gulf circuits, 15 minutes already captures most changes. We used the 5-minute schedule for Qatar and Abu Dhabi as well, because storage is not a constraint and it keeps the three weekends comparable.
* **OpenF1 sessions:** all `15` weekend sessions (five per weekend) were stored exactly once, 45 minutes after they ended, each with weather, laps and stints. OpenF1 treats a session as live from 30 minutes before it starts until 30 minutes after it ends; `387` runs have `openf1_session = null`, of which `386` fall inside those live windows and one (6 Dec 21:35 UTC) outside. OpenF1 lists no session after the 6 Dec race.
* **Weather at the circuits (OpenF1 measurements, 15 sessions):**

  | Circuit | weather records | air temperature | records with rain |
  | :--- | ---: | ---: | ---: |
  | Las Vegas | 476 | 11.6–15.3 °C | 36 (all in Practice 1) |
  | Lusail | 481 | 22.0–26.7 °C | 0 |
  | Yas Marina | 478 | 24.8–28.5 °C | 1 (Practice 2) |

  Las Vegas Practice 1 was wet: only `20` laps were recorded, against `276–1,157` in every other session.
* **Missing runs:** `130` of `3,394` expected runs (3.8%) are missing.

  | Period (UTC) | Cadence | Expected | Missing | Of which at minute `:00` |
  | :--- | :--- | ---: | ---: | ---: |
  | Las Vegas window, 19 Nov 19:20 – 22 Nov 22:00 | 5 min | 897 | 21 | 20 of 75 slots |
  | 22 Nov 23:00 – 26 Nov 23:00 | hourly at `:00` | 97 | 25 | 25 of 97 |
  | Qatar window, 26 Nov 23:45 – 30 Nov 22:15 | 5 min | 1,135 | 39 | 25 of 95 slots |
  | Abu Dhabi window, 3 Dec 22:05 – 7 Dec 22:15 | 5 min | 1,155 | 44 | 32 of 96 slots |
  | 30 Nov 23:15 – 9 Dec 13:15 (outside the Abu Dhabi window) | hourly at `:15` | 110 | 1 | – |

  Moving the hourly runs to minute `:15` cut their loss from 26% to 1%. The 5-minute windows kept `*/5`, so their `:00` slots still failed 26–33% of the time and their `:30` slots 1–10% (Las Vegas 1 of 75, Qatar 9 of 94, Abu Dhabi 8 of 96).
* **Data quality:** OpenF1 `track_temperature` is `0.0` in `12` of `1,435` weather records (3 Las Vegas, 5 Lusail, 4 Yas Marina), isolated sensor glitches; `normalise.sh` treats them as missing.

### Research findings (`data/findings.json`)

**1. Forecast error by lead time (all circuits).** MAE is the mean absolute error; bias is forecast minus measured.

| Lead time (h) | Session hours | Temp. MAE (°C) | Temp. bias (°C) | Wind MAE (km/h) | Wind bias (km/h) |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 0 | 39 | 1.21 | -1.01 | 5.41 | 4.80 |
| 24 | 33 | 1.18 | -0.94 | 7.75 | 7.35 |
| 48 | 27 | 0.74 | -0.26 | 6.89 | 6.51 |
| 72 | 22 | 0.71 | -0.54 | 8.16 | 7.57 |
| 96 | 22 | 0.58 | -0.23 | 8.11 | 7.85 |
| 120 | 23 | 0.95 | 0.08 | 8.43 | 8.11 |
| 144 | 25 | 0.98 | 0.25 | 7.25 | 7.12 |

* The combined table hides the effect of lead time, because its rows do not cover the same hours: Las Vegas has the largest temperature errors (2.67 °C at 0 h, 3.14 °C at 24 h) but no measured hours at lead times above 48 h. Each circuit should be read separately (`by_circuit` in `data/findings.json`).
* Within a circuit, the temperature error grows with lead time, although not at every step. At Yas Marina, where all lead times cover the same 13 hours, the MAE rises from 0.47 °C at 0 h to 1.14 °C at 144 h; at Lusail it rises from 0.50 °C to 0.81 °C (9–13 hours per lead time).
* The wind error grows at Lusail (MAE from 3.37 to 7.60 km/h), but at Yas Marina it is about 9 km/h at almost every lead time.
* The wind forecast is too high on average at every lead time. A possible reason is that it is for 10 m above ground, while the trackside sensors may be lower.

**2. Track conditions, lap pace and tyre age (correlation, dry hours only).**

| Circuit | Dry hours | Track temp. / lap time | Wind / lap time | Track temp. / tyre age | Wind / tyre age |
| :--- | ---: | ---: | ---: | ---: | ---: |
| Las Vegas | 8 | -0.48 | 0.62 | -0.45 | -0.35 |
| Lusail | 10 | 0.04 | -0.16 | 0.08 | 0.01 |
| Yas Marina | 9 | 0.67 | 0.59 | -0.15 | -0.34 |

* There is no pattern that holds at all three circuits. With only 8–10 hours each, and practice, qualifying and race hours mixed together, these values are hints and not proof.

### Reproducing these numbers

Run from the repository root.

```bash
# 1. number and size of all raw files
find raw -type f -printf '%s\n' | awk '{s+=$1} END {printf "%d files, %.2f MB\n", NR, s/1e6}'

# 2. size per UTC day
for d in raw/*/; do printf '%s %4d files %5.2f MB\n' "$(basename $d)" "$(ls $d | wc -l)" "$(find $d -type f -printf '%s\n' | awk '{s+=$1} END {print s/1e6}')"; done

# 3. all missing runs with date and time (the same check as 3 and 4 below, in one script)
bin/gaps.sh

# 3a. missing 5-minute slots in a window, counted by minute of the hour (output: count, minute)
missing() { t=$(date -u -d "$1" +%s); end=$(date -u -d "$2" +%s); while [ "$t" -le "$end" ]; do f="raw/$(date -u -d @$t +%Y-%m-%d/%H%M).json"; [ -e "$f" ] || date -u -d @$t +%M; t=$((t+300)); done | sort | uniq -c; }
missing '2026-11-19 19:20' '2026-11-22 22:00'   # Las Vegas
missing '2026-11-26 23:45' '2026-11-30 22:15'   # Qatar
missing '2026-12-03 22:05' '2026-12-07 22:15'   # Abu Dhabi

# 4. missing hourly runs
hourly_missing() { t=$(date -u -d "$1" +%s); end=$(date -u -d "$2" +%s); n=0; m=0; while [ "$t" -le "$end" ]; do n=$((n+1)); [ -e "raw/$(date -u -d @$t +%Y-%m-%d/%H%M).json" ] || m=$((m+1)); t=$((t+3600)); done; echo "$1 -> $2: $m of $n missing"; }
hourly_missing '2026-11-22 23:00' '2026-11-26 23:00'   # hourly at :00
hourly_missing '2026-11-30 23:15' '2026-12-03 21:15'   # hourly at :15, before the Abu Dhabi window
hourly_missing '2026-12-07 23:15' '2026-12-09 13:15'   # hourly at :15, after it

# 5. OpenF1: runs without session metadata (live windows), the ones on 6 Dec, and files that store a session
grep -l '"openf1_session": null' raw/*/*.json | wc -l
grep -l '"openf1_session": null' raw/2026-12-06/*.json | sed 's#.*/##; s#.json##' | tr '\n' ' '
grep -l '"openf1_stored_session_key": [0-9]' raw/*/*.json | wc -l

# 6. measured weather per circuit (air temperature range, records with rain, track temperature readings of 0.0)
for f in $(grep -l '"openf1_stored_session_key": [0-9]' raw/*/*.json); do jq -c 'select(.openf1_session[0].circuit_short_name != "Interlagos") | {c: (.openf1_session[0].circuit_short_name | sub(" Circuit$"; "")), n: (.openf1_weather|length), air: [.openf1_weather[].air_temperature], rain: ([.openf1_weather[] | select(.rainfall > 0)] | length), zero: ([.openf1_weather[] | select(.track_temperature == 0)] | length)}' "$f"; done | jq -s -c 'group_by(.c) | map({circuit: .[0].c, records: (map(.n)|add), air_min: (map(.air[])|min), air_max: (map(.air[])|max), rain_records: (map(.rain)|add), zero_track: (map(.zero)|add)})[]'

# 7. distinct hourly forecasts at 5/15/30/60-minute sampling, 20-22 Nov (idx: 0 = Las Vegas, 1 = Lusail, 2 = Yas Marina)
idx=0
for f in raw/2026-11-2[012]/*.json; do b=$(basename "$f" .json); echo "$b $(jq -c ".open_meteo[$idx].hourly" "$f" | md5sum | cut -c1-12)"; done > /tmp/hourly.txt
for s in 5 15 30 60; do awk -v s=$s '(substr($1,3,2)+0) % s == 0 {print $2}' /tmp/hourly.txt | sort -u | wc -l | sed "s/^/every $s min: /"; done

# 8. Las Vegas Practice 1: rain flags, laps, air temperature
jq -c '{records:(.openf1_weather|length), rain_flag:([.openf1_weather[]|select(.rainfall>0)]|length), laps:(.openf1_laps|length), air_min:([.openf1_weather[].air_temperature]|min), air_max:([.openf1_weather[].air_temperature]|max)}' raw/2026-11-20/0215.json
```

---

## 5. What broke and how we handled it

* **Runs missing at round times (20 Nov – 9 Dec 2026):**
  * **What we saw and how we diagnosed it:** After the Las Vegas weekend we compared the expected with the existing files in `raw/` and repeated the check for the later weeks (table in section 4): `130` of `3,394` expected runs are missing. They are not spread evenly over the hour. In the 5-minute windows the `:00` slots failed in 26–33% of cases (Las Vegas 20 of 75, Qatar 25 of 95, Abu Dhabi 32 of 96) and the `:30` slots in 1–10%, while all other minutes together lost 0–5 runs per window. The hourly runs at `:00` (22–26 Nov) lost 25 of 97 (26%).
  * **Cause:** not identified. The failure rate depends on the minute of the hour (`:00` 26–33%, `:30` 1–10%, other minutes close to 0%), which points to load or rate limiting at round times on the shared course server or its network address. When the Open-Meteo request fails, `collect.sh` correctly writes nothing. The error text was not recorded: `curl -sf` hides it and stderr was not logged.
  * **Handling:** gaps stay gaps and nothing is filled in. The hourly job was moved from minute 0 to minute 15 (first `:15` run in `raw/`: 30 Nov 23:15 UTC), and its loss fell from 26% (25 of 97) to 1% (1 of 110). The 5-minute windows kept `*/5`, so they still lose round-minute slots. For Homework 6 `collect.sh` was hardened (`--retry 3`, `--max-time 60`, user agent, HTTP 200 check, `curl -sS` shows errors), but that version was committed after the last run and has not been used in production.
  * **Why this fix:** the failures follow the minute of the hour, so moving the schedule is the cheapest test of the hypothesis, and the result supports it. Retries cover short outages without ever writing a partial file.

* **OpenF1 refuses unauthenticated requests during live windows (every session):**
  * **What we saw and how we diagnosed it:** `openf1_session` is `null` in `387` runs. We compared them with the start and end times of the 15 weekend sessions: `386` fall between 30 minutes before a session starts and 30 minutes after it ends. One (6 Dec 21:35 UTC) falls hours after the Abu Dhabi race and is a single failed request of unknown cause.
  * **Cause:** OpenF1's free tier serves only historical data; live data needs a paid sponsor account, which the course does not allow.
  * **Handling:** `collect.sh` stores `null` instead of session data, waits until the session is at least 45 minutes past its end, and then stores the session once (`openf1_stored_session_key` marks it). This is expected behaviour, not a bug, and `normalise.sh` leaves these hours as `NA`.

* **First version of `collect.sh` would have stored the same OpenF1 session on every run (found in code review, 18–19 Nov 2026, before deployment on the course server):**
  * **What we saw and how we diagnosed it:** We expected `session_key=latest` to return an empty list between sessions. It returns the whole last finished session instead. The first run that stored the São Paulo race produced a `744,541`-byte file, against about `22 KB` for a normal run.
  * **Cause:** `latest` always points to the most recent session, so every run downloaded and stored the same data again. At the 5-minute cadence that is about `215 MB` per day, which would have used up the 500 MB quota within days.
  * **Handling:** Fixed in commit `2609f3b` (19 Nov): each finished session is stored once, files are written atomically and never overwritten, and failed downloads store `null`.
  * **Why this fix:** it keeps one copy of each session, never leaves a partial file in `raw/`, and stays far below the storage limit.

* **No OpenF1 data for the 8 Dec Abu Dhabi post-season test:**
  * **What we saw and how we diagnosed it:** After the 6 Dec race, `session_key=latest` stayed on the race in every run until the last run (9 Dec 13:15 UTC), and there are no live-window `null` runs on 8 Dec.
  * **Cause:** OpenF1 did not list a session for the test; we cannot tell whether it covers tests at all.
  * **Handling:** the test is not counted as a measured session in this README or in `SOURCE.md`; forecast hours after the race have no measured counterpart.

* **Schema transition between manual files and automated runs (16–19 Nov 2026):**
  * **What we saw and how we diagnosed it:** The first manual samples (from 16 Nov) store a single-circuit Las Vegas Open-Meteo object at the root of the file, while automated runs store a three-circuit `open_meteo` array next to the OpenF1 keys.
  * **Cause:** we validated the single-circuit request first and expanded to the full three-circuit contract before the server deployment.
  * **Handling:** all early files stay in `raw/` unchanged (no history was rewritten), and `SOURCE.md` documents that `normalise.sh` must parse both formats.

---

## 6. What we would do differently

* **Start collecting earlier for the first weekend:** The first automated 5-minute run was on 19 Nov at 19:20 UTC, about 57 hours before the Las Vegas race (22 Nov, 04:00 UTC). Longer lead times exist only from four manual samples (16–19 Nov), so the 0–144 hour analysis will be thin for Las Vegas. Qatar and Abu Dhabi are covered continuously (with the gaps above) for the whole 144-hour range.
* **Round minutes on a shared server:** we moved the hourly job to `:15` but left the 5-minute job on `*/5`, so round-minute slots kept failing in the Qatar and Abu Dhabi windows. Showing curl errors and retrying was added only in Homework 6, after the last run.
* **Log why a run failed:** write stderr to a log file so every gap in `raw/` has an explanation, without ever filling gaps.
* **Test an API's behaviour and response size before writing the script:** a single request for `session_key=latest` would have shown the duplication problem immediately.

*(Additional end-of-project reflections will be added in Week 13.)*
