#!/bin/bash

# Reads data/dataset.csv and writes data/findings.json which answers the research questions
# 1. How does the forecast error grow with lead time?
# 2. How do track temperature and wind relate to lap pace and tyre age?
# Run from the repository root: bin/analyse.sh

export LC_ALL=C
input="data/dataset.csv"
output="data/findings.json"

if [ ! -f "$input" ]; then
    echo "Error: $input does not exist, run bin/normalise.sh first"
    exit 1
fi

# Temporary folder for the intermediate tables, deleted when the script ends
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Converts a csv table with a header row to a json array of objects (NA becomes null)
function to_json {
    jq -R -s 'split("\n") | map(select(length > 0) | split(",")) | .[0] as $names | .[1:]
        | map([$names, .] | transpose
        | map({key: .[0], value: (.[1] | if . == "NA" then null else (tonumber? // .) end)})
        | from_entries)' "$1"
}

# Remove quote and keep only the rows of hours that were measured during a session
tr -d '"\r' < "$input" | awk -F ',' '
    NR == 1 { for (i = 1; i <= NF; i++) col[$i] = i; print; next }
    $col["actual_air_temp_c"] != "NA" && $col["actual_air_temp_c"] != "" { print }
' > "$tmp/measured.csv"

if [ "$(wc -l < "$tmp/measured.csv")" -lt 2 ]; then
    echo "Error: no measured session hours found in $input"
    exit 1
fi

# Question 1 forecast error by lead time 
# An hour can have up to 12 forecasts with the same lead time (one every 5 minutes).
# First average them, so that every session hour counts once, and then average the hours.
# mae = mean absolute error, bias = mean of (forecast - measured)
awk -F ',' '
    function abs(x) { return x < 0 ? -x : x }
    NR == 1 { for (i = 1; i <= NF; i++) col[$i] = i; next }
    {
        t = $col["temp_c"]; w = $col["wind_speed_kmh"]; aw = $col["actual_wind_speed_kmh"]
        if (t == "NA" || t == "" || w == "NA" || w == "" || aw == "NA" || aw == "") next
        key = $col["circuit_name"] "," $col["lead_time_h"] "," $col["valid_time_utc"]
        dt = t - $col["actual_air_temp_c"]
        dw = w - aw
        n[key]++
        tabs[key] += abs(dt); tdiff[key] += dt
        wabs[key] += abs(dw); wdiff[key] += dw
    }
    END {
        for (k in n)
            print k "," tabs[k]/n[k] "," tdiff[k]/n[k] "," wabs[k]/n[k] "," wdiff[k]/n[k]
    }
' "$tmp/measured.csv" | sort > "$tmp/hours.csv"

# Averages the hours for every circuit and lead time, and for all circuits together ("All")
awk -F ',' '
    {
        for (j = 1; j <= 2; j++) {
            key = (j == 1 ? $1 : "All") "," $2
            n[key]++; a[key] += $4; b[key] += $5; c[key] += $6; d[key] += $7
        }
    }
    END {
        for (k in n)
            printf "%s,%d,%.2f,%.2f,%.2f,%.2f\n", k, n[k], a[k]/n[k], b[k]/n[k], c[k]/n[k], d[k]/n[k]
    }
' "$tmp/hours.csv" | sort -t ',' -k1,1 -k2,2n > "$tmp/errors.txt"
echo "circuit_name,lead_time_h,session_hours,temp_mae_c,temp_bias_c,wind_mae_kmh,wind_bias_kmh" \
    | cat - "$tmp/errors.txt" > "$tmp/errors.csv"

# Question 2 track conditions, lap pace and tyre age 
# The measured values repeat in every forecast row, so keep one row per circuit and hour
awk -F ',' '
    NR == 1 {
        for (i = 1; i <= NF; i++) col[$i] = i
        print "circuit_name,valid_time_utc,track_temp_c,wind_speed_kmh,rain,median_lap_sec,tyre_compound,avg_tyre_age_laps"
        next
    }
    {
        key = $col["circuit_name"] "," $col["valid_time_utc"]
        if (key in seen) next
        seen[key] = 1
        print key "," $col["actual_track_temp_c"] "," $col["actual_wind_speed_kmh"] "," \
            $col["actual_rainfall"] "," $col["median_lap_duration_sec"] "," \
            $col["dominant_tire_compound"] "," $col["avg_tyre_age_laps"]
    }
' "$tmp/measured.csv" > "$tmp/unsorted.csv"
(head -1 "$tmp/unsorted.csv"; tail -n +2 "$tmp/unsorted.csv" | sort) > "$tmp/session_hours.csv"

# Pearson correlation (-1 to 1) per circuit, because every circuit has a different lap length.
# Only dry hours are used, because rain makes the laps slower regardless of the temperature.
awk -F ',' '
    function add(name, x, y,    k) {
        if (x == "NA" || x == "" || y == "NA" || y == "") return
        k = $1 "," name
        n[k]++; sx[k] += x; sy[k] += y; sxx[k] += x*x; syy[k] += y*y; sxy[k] += x*y
    }
    NR == 1 || $5 != 0 || $5 == "NA" { next }
    {
        add("track_temp_vs_lap_time", $3, $6)
        add("wind_vs_lap_time", $4, $6)
        add("track_temp_vs_tyre_age", $3, $8)
        add("wind_vs_tyre_age", $4, $8)
    }
    END {
        for (k in n) {
            vx = n[k]*sxx[k] - sx[k]*sx[k]
            vy = n[k]*syy[k] - sy[k]*sy[k]
            r = "NA"
            if (n[k] >= 3 && vx > 1e-9 && vy > 1e-9)
                r = sprintf("%.2f", (n[k]*sxy[k] - sx[k]*sy[k]) / sqrt(vx*vy))
            print k "," n[k] "," r
        }
    }
' "$tmp/session_hours.csv" | sort > "$tmp/corr.txt"
echo "circuit_name,relation,dry_hours,correlation" | cat - "$tmp/corr.txt" > "$tmp/corr.csv"

# Write everything to one json file
to_json "$tmp/errors.csv" > "$tmp/errors.json"
to_json "$tmp/corr.csv" > "$tmp/corr.json"
to_json "$tmp/session_hours.csv" > "$tmp/session_hours.json"

jq -n --slurpfile errors "$tmp/errors.json" --slurpfile corr "$tmp/corr.json" \
    --slurpfile hours "$tmp/session_hours.json" '{
    forecast_error: {
        question: "How does the forecast error grow with lead time?",
        all_circuits: ($errors[0] | map(select(.circuit_name == "All"))),
        by_circuit: ($errors[0] | map(select(.circuit_name != "All")))
    },
    lap_pace: {
        question: "How do track temperature and wind relate to lap pace and tyre age?",
        correlations: $corr[0],
        session_hours: $hours[0]
    }
}' > "$tmp/findings.json" || exit 1

mv "$tmp/findings.json" "$output"
echo "Created $output"
