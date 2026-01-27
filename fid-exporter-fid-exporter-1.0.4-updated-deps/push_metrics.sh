#!/bin/sh

# Enable strict error handling
set -euo pipefail

# Function to log messages with timestamp
log() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1"
}

# Function to verify pushgateway availability
check_pushgateway() {
    if curl -sf "${PUSHGATEWAY_URI}/-/healthy" > /dev/null 2>&1; then
        return 0
    fi
    return 1
}

# Function to push metrics with retry logic
push_metrics_with_retry() {
    local metrics_file="$1"
    local retry_interval=30  # 30 seconds between retries
    local max_attempts=3     # Number of attempts before waiting for next cron cycle
    local attempt=1

    while [ $attempt -le $max_attempts ]; do
        if check_pushgateway; then
            if curl -sf --data-binary @"${metrics_file}" "${PUSHGATEWAY_URI}/metrics/job/${JOB_NAME}/instance/${INSTANCE_NAME}"; then
                log "Successfully pushed metrics to Pushgateway"
                return 0
            fi
        fi

        log "Failed to push metrics (attempt ${attempt}/${max_attempts}). Retrying in ${retry_interval} seconds..."
        sleep ${retry_interval}
        attempt=$((attempt + 1))
    done

    log "Failed to push metrics after ${max_attempts} attempts. Will try again in next cron cycle."
    return 1
}

# Assign default values if not provided
JOB_NAME=${JOB_NAME:-fid-targets}
INSTANCE_NAME=${INSTANCE_NAME:-$(hostname)}

log "JOB_NAME is set to '${JOB_NAME}'."
log "INSTANCE_NAME is set to '${INSTANCE_NAME}'."

# Ensure PUSHGATEWAY_URI is set
if [ -z "${PUSHGATEWAY_URI:-}" ]; then
    log "Error: PUSHGATEWAY_URI environment variable is not set."
    exit 1
else
    log "PUSHGATEWAY_URI is set to '${PUSHGATEWAY_URI}'."
fi

# Set curl timeout
CURL_TIMEOUT=15  # seconds

# Create temp file for metrics
METRICS_FILE=$(mktemp -p /fluentd/log)
trap 'rm -f ${METRICS_FILE}' EXIT

# Fetch metrics from local exporter
log "Fetching metrics from http://localhost:9095/metrics"
if ! curl -sf --max-time $CURL_TIMEOUT "http://localhost:9095/metrics" -o "${METRICS_FILE}"; then
    log "Error: Failed to fetch metrics from localhost:9095/metrics"
    exit 1
fi

log "Successfully fetched metrics from localhost:9095/metrics"

# Push metrics with retry logic
push_metrics_with_retry "${METRICS_FILE}"
