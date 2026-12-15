#!/usr/bin/env bash
# bin/normalise.sh - builds data/dataset.csv from all files in raw/. Takes no arguments.
#
# One row = one Open-Meteo forecast for one circuit and one target hour, as issued in one
# collection, for lead times 0, 24, ..., 144 hours. Each row is left-joined on
# (circuit_name, valid_time_utc) with hourly aggregated OpenF1 measurements (NA when there
# was no session in that hour). Columns and rules: SOURCE.md, sections iii and v.
# Running it twice on the same raw/ gives the same file (sorted, no random parts).
# Needs: bash, jq, sort, grep, GNU date.
set -euo pipefail
cd "$(dirname "$0")/.."

out=data/dataset.csv
lookup=data/circuits.csv

# (a) delete the old table if it exists
rm -f "$out"

mkdir -p data .tmp
f1=$(mktemp .tmp/openf1.XXXXXX)
rows=$(mktemp .tmp/rows.XXXXXX)
trap 'rm -f "$f1" "$rows"' EXIT

# Circuit lookup table (circuits.csv) as a JSON array for jq
circuits=$(jq -R -s 'split("\n") | .[1:] | map(select(length > 0) | split(",")
  | {name: .[0], lat: (.[1] | tonumber), lon: (.[2] | tonumber), f1: .[3]})' "$lookup")

# 1) OpenF1: find the files that store a session, keep only sessions at our three circuits
session_files=()
for f in $(grep -l '"openf1_stored_session_key": [0-9]' raw/*/*.json || true); do
  name=$(jq -r '.openf1_session[0].circuit_short_name | sub(" Circuit$"; "")' "$f")
  if grep -q ",$name$" "$lookup"; then
    session_files+=("$f")
  else
    echo "normalise.sh: skipping OpenF1 session in $f ($name is not one of our circuits)" >&2
  fi
done

# 2) OpenF1: one record per weather reading and per lap, then aggregated per circuit and UTC hour.
#    Result: {"Las_Vegas|2026-11-20T02:00:00Z": [air, track, wind, rain, median_lap, compound, tyre_age], ...}
jq -n --argjson c "$circuits" '
  def hour: .[0:13] + ":00:00Z";
  def mean: if length == 0 then null else add / length end;
  def median: sort | if length == 0 then null
                     elif length % 2 == 1 then .[(length - 1) / 2]
                     else (.[length / 2 - 1] + .[length / 2]) / 2 end;
  def r($n): if . == null then null else (. * pow(10; $n) | round) / pow(10; $n) end;

  [ inputs
    | (.openf1_session[0].circuit_short_name | sub(" Circuit$"; "")) as $f1name
    | ($c[] | select(.f1 == $f1name) | .name) as $circuit
    | .openf1_stints as $stints
    | ( (.openf1_weather[] | select(.date != null)
         | {k: ($circuit + "|" + (.date | hour)), kind: "w",
            air: .air_temperature,
            track: (if .track_temperature == 0 then null else .track_temperature end),
            wind: .wind_speed, rain: .rainfall}),
        (.openf1_laps[] | select(.date_start != null) | . as $lap
         | ([ $stints[]
              | select(.session_key == $lap.session_key and .driver_number == $lap.driver_number
                       and (.lap_start | type) == "number" and (.lap_end | type) == "number"
                       and ($lap.lap_number | type) == "number"
                       and .lap_start <= $lap.lap_number and $lap.lap_number <= .lap_end) ]
            | sort_by(.lap_start, .stint_number) | last) as $st
         | {k: ($circuit + "|" + (.date_start | hour)), kind: "l",
            dur: (if .is_pit_out_lap != true then .lap_duration else null end),
            compound: (if $st == null or $st.compound == "UNKNOWN" then null else $st.compound end),
            age: (if $st != null and $st.tyre_age_at_start != null
                  then $st.tyre_age_at_start + ($lap.lap_number - $st.lap_start) else null end)}) )
  ]
  | group_by(.k)
  | map( [.[] | select(.kind == "w")] as $w
       | [.[] | select(.kind == "l")] as $l
       | {key: .[0].k,
          value: [ ([$w[].air | numbers] | mean | r(2)),
                   ([$w[].track | numbers] | mean | r(2)),
                   ([$w[].wind | numbers] | mean | if . == null then null else . * 3.6 end | r(2)),
                   (if ($w | length) == 0 then null
                    elif any($w[]; (.rain | type) == "number" and .rain > 0) then 1 else 0 end),
                   ([$l[].dur | numbers] | median | r(3)),
                   ([$l[].compound | strings]
                    | if length == 0 then null
                      else group_by(.) | map({c: .[0], n: length}) | sort_by(-.n, .c) | .[0].c end),
                   ([$l[].age | numbers] | mean | r(2)) ]} )
  | from_entries
' "${session_files[@]}" > "$f1"

# 3) Open-Meteo: every file in raw/ (both the old single-object format and the bundle format),
#    every circuit, lead times 0..144 h. The OpenF1 columns are joined by (circuit, hour).
jq -r --argjson c "$circuits" --slurpfile f1 "$f1" '
  input_filename as $path
  | ($path | capture("(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})/(?<h>[0-9]{2})(?<m>[0-9]{2})\\.json$")) as $p
  | ($p.d + "T" + $p.h + ":" + $p.m + ":00Z") as $sample
  | ($p.d + "T" + $p.h + ":00:00Z" | fromdateiso8601) as $hour0
  | (if has("open_meteo") then .open_meteo[] else . end) as $om
  | ($c | min_by((.lat - $om.latitude) * (.lat - $om.latitude)
                 + (.lon - $om.longitude) * (.lon - $om.longitude)) | .name) as $circuit
  | (0, 24, 48, 72, 96, 120, 144) as $lead
  | ($hour0 + $lead * 3600 | strftime("%Y-%m-%dT%H:%M")) as $t
  | ($om.hourly.time | index($t)) as $i
  | select($i != null)
  | ($t + ":00Z") as $valid
  | [ $sample, $circuit, $lead, $valid,
      $om.hourly.temperature_2m[$i], $om.hourly.precipitation_probability[$i],
      $om.hourly.precipitation[$i], $om.hourly.wind_speed_10m[$i], $om.hourly.wind_direction_10m[$i] ]
    + ($f1[0][$circuit + "|" + $valid] // [null, null, null, null, null, null, null])
  | map(if . == null then "NA" else tostring end) | join(",")
' raw/*/*.json > "$rows"

# 4) Header first, then the rows sorted by sample time, circuit and lead time
echo "sample_timestamp_utc,circuit_name,lead_time_h,valid_time_utc,temp_c,precip_prob_pct,precip_mm,wind_speed_kmh,wind_dir_deg,actual_air_temp_c,actual_track_temp_c,actual_wind_speed_kmh,actual_rainfall,median_lap_duration_sec,dominant_tire_compound,avg_tyre_age_laps" > "$out"
LC_ALL=C sort -t, -k1,1 -k2,2 -k3,3n "$rows" >> "$out"

echo "normalise.sh: wrote $out ($(( $(wc -l < "$out") - 1 )) rows)"
