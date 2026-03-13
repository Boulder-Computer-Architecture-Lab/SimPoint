#!/usr/bin/env bash
# run_simpoints.sh
# For each *.bb.gz file in simpoints/, runs: ./simpoint simpoints/<name>.bb.gz

set -euo pipefail

SIMPOINTS_DIR="spec"
SIMPOINT_BIN="./simpoint"
OUTPUT_DIR="results"
SUMMARY_FILE="$OUTPUT_DIR/top3_summary.txt"
TOP_N=3

if [[ ! -d "$SIMPOINTS_DIR" ]]; then
    echo "Error: directory '$SIMPOINTS_DIR' not found" >&2
    exit 1
fi

if [[ ! -d "$OUTPUT_DIR" ]]; then
    mkdir "$OUTPUT_DIR"
fi

if [[ ! -x "$SIMPOINT_BIN" ]]; then
    echo "Error: '$SIMPOINT_BIN' not found or not executable" >&2
    exit 1
fi

# ─────────────────────────────────────────────────────────────
# SECTION 1: Run SimPoint on every benchmark
# ─────────────────────────────────────────────────────────────

count=0
for bbfile in "$SIMPOINTS_DIR"/*.bb; do
    [[ -e "$bbfile" ]] || { echo "No .bb files found in '$SIMPOINTS_DIR'"; exit 0; }

    name=$(basename "$bbfile" .bb)
    echo "Running simpoint for: $name"
    "$SIMPOINT_BIN" \
        -maxK 30 \
        -numInitSeeds 1 \
        -loadFVFile "$bbfile" \
        -saveSimpoints   "$OUTPUT_DIR/${name}.simpoints" \
        -saveSimpointWeights "$OUTPUT_DIR/${name}.weights"

    count=$((count + 1))  # Fix: avoids bash arithmetic false-exit
done

echo "Done. Ran simpoint on $count file(s)."

# ─────────────────────────────────────────────────────────────
# SECTION 2: Extract top-3 simpoints by weight per benchmark
#
# File formats (space-separated, second column is cluster ID):
#   .simpoints  →  <interval>  <cluster_id>
#   .weights    →  <weight>    <cluster_id>
#
# Strategy:
#   1. Sort .weights descending by weight, take top N cluster IDs
#   2. Join against .simpoints on cluster ID to get the interval
#   3. Write ranked results into the shared summary file
# ─────────────────────────────────────────────────────────────
echo "Extracting top-$TOP_N simpoints by weight..."

# Write summary header
{
    echo "========================================"
    echo "  Top-$TOP_N SimPoints by Weight — Summary"
    echo "  Generated: $(date)"
    echo "========================================"
} > "$SUMMARY_FILE"

for weights_file in "$OUTPUT_DIR"/*.weights; do
    [[ -e "$weights_file" ]] || continue

    name=$(basename "$weights_file" .weights)
    simpoints_file="$OUTPUT_DIR/${name}.simpoints"

    if [[ ! -f "$simpoints_file" ]]; then
        echo "  Warning: no matching .simpoints file for '$name', skipping." >&2
        continue
    fi

    # Use awk to:
    #   Pass 1 — load all intervals from .simpoints indexed by cluster_id
    #   Pass 2 — read weights, sort descending, print top N with rank
    awk -v top="$TOP_N" -v bench="$name" '
        # Pass 1: load simpoints file (interval cluster_id)
        FNR == NR {
            interval[int($2)] = int($1)
            next
        }
        # Pass 2: collect weights (weight cluster_id)
        {
            weight[int($2)] = $1
            cluster_ids[int($2)] = int($2)
        }
        END {
            # Gather and sort cluster IDs by weight descending
            n = 0
            for (cid in weight) {
                ids[n++] = cid
            }
            # Bubble sort descending by weight (n is small, ≤ maxK=30)
            for (i = 0; i < n-1; i++) {
                for (j = i+1; j < n; j++) {
                    if (weight[ids[j]] > weight[ids[i]]) {
                        tmp = ids[i]; ids[i] = ids[j]; ids[j] = tmp
                    }
                }
            }

            printf "\n----------------------------------------\n"
            printf "Benchmark : %s\n", bench
            printf "%-6s  %-12s  %-10s  %s\n", "Rank", "Interval", "Weight", "Cluster ID"
            printf "%-6s  %-12s  %-10s  %s\n", "----", "--------", "------", "----------"

            limit = (top < n) ? top : n
            for (i = 0; i < limit; i++) {
                cid = ids[i]
                printf "%-6d  %-12d  %-10.6f  %d\n", i+1, interval[cid], weight[cid], cid
            }
        }
    ' "$simpoints_file" "$weights_file" >> "$SUMMARY_FILE"

done

echo "" >> "$SUMMARY_FILE"
echo "========================================" >> "$SUMMARY_FILE"

echo "Summary written to: $SUMMARY_FILE"