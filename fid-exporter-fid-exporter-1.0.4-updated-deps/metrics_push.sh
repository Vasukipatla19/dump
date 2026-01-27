# #!/bin/sh
# while true
# do
# if [[ -z "${PUSH_METRICS_INTERVAL}" ]]; then
#   PUSH_METRICS_INTERVAL=10
#   echo "PUSH_METRICS_INTERVAL environmental variable not found, Assigned 10"
# fi
# sleep $PUSH_METRICS_INTERVAL
# if [[ -z "${JOB_NAME}" ]]; then
#   JOB_NAME=fid-targets
#   echo "JOB_NAME environmental variable not found, Assigned fid-targets"
# fi
# if [[ -z "${INSTANCE_NAME}" ]]; then
#   INSTANCE_NAME=$HOSTNAME
#   echo "INSTANCE_NAME environmental variable not found, Assigned ${HOSTNAME}"
# fi
# curl -sf "http://localhost:9095/metrics" | curl --data-binary @- "${PUSHGATEWAY_URI}/metrics/job/${JOB_NAME}/instance/${INSTANCE_NAME}"
# done


#!/bin/sh

# Default interval for pushing metrics
PUSH_METRICS_INTERVAL=${PUSH_METRICS_INTERVAL:-10}

# Assign default values if not provided
JOB_NAME=${JOB_NAME:-fid-targets}
INSTANCE_NAME=${INSTANCE_NAME:-$HOSTNAME}

while true; do
  echo "Sleeping for $PUSH_METRICS_INTERVAL seconds..."
  sleep "$PUSH_METRICS_INTERVAL"

  # Fetch metrics and check if the request was successful
  if ! curl -sf "http://localhost:9095/metrics" -o /tmp/metrics.out; then
    echo "Error: Failed to fetch metrics from localhost:9095/metrics"
    continue
  fi

  # Push metrics to the push gateway if fetching metrics succeeded
  if ! curl -sf --data-binary @/tmp/metrics.out "${PUSHGATEWAY_URI}/metrics/job/${JOB_NAME}/instance/${INSTANCE_NAME}"; then
    echo "Error: Failed to push metrics to ${PUSHGATEWAY_URI}"
    continue
  fi

  echo "Metrics push succeeded for job=${JOB_NAME}, instance=${INSTANCE_NAME}"
done

