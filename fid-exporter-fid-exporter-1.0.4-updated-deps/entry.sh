#!/bin/sh

# ===========================================================
# Entrypoint Script for FID Exporter and Fluentd
# ===========================================================

# Change the shebang to /bin/bash if you need bash-specific features
# Otherwise, make this script POSIX-compliant

# Function to print the banner
print_colored_banner() {
    printf "\033[1;96m"  # Bright cyan color and bold text
    cat << "EOF"

██████╗   █████╗  ██████╗  ██╗  █████╗  ███╗   ██╗████████╗    ██╗      ██████╗  ██████╗  ██╗  ██████╗
██╔══██╗ ██╔══██╗ ██╔══██╗ ██║ ██╔══██╗ ████╗  ██║╚══██╔══╝    ██║     ██╔═══██╗ ██╔════╝ ██║ ██╔════╝
██████╔╝ ███████║ ██║  ██║ ██║ ███████║ ██╔██╗ ██║   ██║       ██║     ██║   ██║ ██║  ███╗██║ ██║
██╔══██╗ ██╔══██║ ██║  ██║ ██║ ██╔══██║ ██║╚██╗██║   ██║       ██║     ██║   ██║ ██║   ██║██║ ██║
██║  ██║ ██║  ██║ ██████╔╝ ██║ ██║  ██║ ██║ ╚████║   ██║       ███████╗╚██████╔╝ ╚██████╔╝██║ ╚██████╗
╚═╝  ╚═╝ ╚═╝  ╚═╝ ╚═════╝  ╚═╝ ╚═╝  ╚═╝ ╚═╝  ╚═══╝   ╚═╝       ╚══════╝ ╚═════╝   ╚═════╝ ╚═╝  ╚═════╝

██╗██████╗ ██████╗ ███╗   ███╗    ███████╗██╗  ██╗██████╗  ██████╗ ██████╗ ████████╗███████╗██████╗
██║██╔══██╗██╔══██╗████╗ ████║    ██╔════╝╚██╗██╔╝██╔══██╗██╔═══██╗██╔══██╗╚══██╔══╝██╔════╝██╔══██╗
██║██║  ██║██║  ██║██╔████╔██║    █████╗   ╚███╔╝ ██████╔╝██║   ██║██████╔╝   ██║   █████╗  ██████╔╝
██║██║  ██║██║  ██║██║╚██╔╝██║    ██╔══╝   ██╔██╗ ██╔═══╝ ██║   ██║██╔══██╗   ██║   ██╔══╝  ██╔══██╗
██║██████╔╝██████╔╝██║ ╚═╝ ██║    ███████╗██╔╝ ██╗██║     ╚██████╔╝██║  ██║   ██║   ███████╗██║  ██║
╚═╝╚═════╝ ╚═════╝ ╚═╝     ╚═╝    ╚══════╝╚═╝  ╚═╝╚═╝      ╚═════╝ ╚═╝  ╚═╝   ╚═╝   ╚══════╝╚═╝  ╚═╝

EOF
    printf "\033[0m"  # Reset color
}

# Default values for environment variables
: "${SCRIPT_DIR:=/fluentd/bin}"
: "${CRONJOBS_DIR:=/fluentd/cronjobs}"
: "${PUSH_MODE:=false}"
: "${FLUENTD_ENABLE:=false}"
: "${PUSH_METRICS_CRON:=* * * * *}"
: "${ELASTICSEARCH_HOST_PORT:=9200}"
: "${JOB_NAME:=fid-cluster}"
: "${ELASTICSEARCH_TYPE:=elasticsearch}"
: "${MAX_STARTUP_WAIT:=60}"  # Maximum seconds to wait for startup
: "${RETRY_INTERVAL:=30}"    # Seconds between retry attempts

# Function to log messages with timestamp and log level
log() {
    _level="$1"
    _message="$2"
    printf "[%s] [%s] %s\n" "$(date '+%Y-%m-%d %H:%M:%S')" "${_level}" "${_message}"
}

# Enhanced error logging with line numbers
log_error() {
    _message="$1"
    _line_number="${2:-}"

    if [ -n "$_line_number" ]; then
        log "ERROR" "Line ${_line_number}: ${_message}"
    else
        log "ERROR" "${_message}"
    fi
    # Skip stack trace in POSIX shell as 'caller' is not available
}

# Function to clean up processes on exit
cleanup() {
    _exit_code=$?
    log "INFO" "Cleaning up processes..."

    # Kill Fluentd if running
    if [ -f "/fluentd/log/fluentd.pid" ]; then
        _pid=$(cat /fluentd/log/fluentd.pid)
        kill "${_pid}" 2>/dev/null || true
    fi

    # Kill any remaining background processes
    _jobs_pids=$(jobs -p)
    if [ -n "$_jobs_pids" ]; then
        # shellcheck disable=SC2086
        kill ${_jobs_pids} 2>/dev/null || true
    fi

    exit "${_exit_code}"
}

# Enhanced Pushgateway connectivity check with timeout
verify_pushgateway() {
    _start_time=$(date +%s)
    _timeout=300  # 5 minutes timeout

    while true; do
        if curl -sf "${PUSHGATEWAY_URI}/-/healthy" > /dev/null 2>&1; then
            log "INFO" "Successfully connected to Pushgateway at ${PUSHGATEWAY_URI}"
            return 0
        fi

        _current_time=$(date +%s)
        _elapsed=$((_current_time - _start_time))

        if [ ${_elapsed} -ge ${_timeout} ]; then
            log_error "Timed out waiting for Pushgateway after ${_timeout} seconds"
            return 1
        fi

        log "WARN" "Failed to connect to Pushgateway. Retrying in ${RETRY_INTERVAL} seconds..."
        sleep "${RETRY_INTERVAL}"
    done
}

# Function to verify required directories exist
verify_directories() {
    # Create directories one by one instead of using arrays
    for _dir in "/fluentd/log" "/fluentd/etc" "${SCRIPT_DIR}" "${CRONJOBS_DIR}"; do
        if ! mkdir -p "${_dir}"; then
            log_error "Failed to create directory: ${_dir}"
            return 1
        fi
    done
}

# Function to validate configuration files
validate_fluentd_config() {
    _config_file="$1"

    if ! bundle exec fluentd --dry-run --config "${_config_file}"; then
        log_error "Fluentd configuration validation failed for ${_config_file}"
        return 1
    fi
}

# Function to start Fluentd with proper logging and rotation
start_fluentd() {
    _config_file="$1"
    _log_file="/fluentd/log/fluentd.log"

    # Validate config before starting
    validate_fluentd_config "${_config_file}" || return 1

    # Start Fluentd with log rotation
    bundle exec fluentd --config "${_config_file}" \
            --daemon /fluentd/log/fluentd.pid \
            --log "${_log_file}" \
            --log-rotate-size 10485760 \
            --log-rotate-age 0 \
            --suppress-repeated-stacktrace \
            --enable-input-metrics \
            --enable-size-metrics || {
        log_error "Failed to start Fluentd"
        return 1
    }

    # Wait for log file creation
    _counter=0
    while [ ! -s "${_log_file}" ] && [ ${_counter} -lt "${MAX_STARTUP_WAIT}" ]; do
        sleep 1
        _counter=$((_counter + 1))
    done

    if [ ! -s "${_log_file}" ]; then
        log_error "Fluentd log file not created after ${MAX_STARTUP_WAIT} seconds"
        return 1
    fi

    # Monitor log file
    tail -f "${_log_file}" &
}

# Set up signal handlers
trap cleanup EXIT
trap 'log_error "Received SIGINT"; exit 130' INT
trap 'log_error "Received SIGTERM"; exit 143' TERM

# Main execution starts here
main() {
    # Print the banner first
    print_colored_banner

    log "INFO" "===============================-INITIALIZING-================================================"
    log "INFO" "Initializing fid-exporter"
    log "INFO" "============================================================================================="

    # Verify required directories
    verify_directories || exit 1

    # Log environment configuration
    log "INFO" "Environment Configuration:"
    log "INFO" "- PUSH_MODE: ${PUSH_MODE}"
    log "INFO" "- FLUENTD_ENABLE: ${FLUENTD_ENABLE}"
    log "INFO" "- ELASTICSEARCH_HOST: ${ELASTICSEARCH_HOST:-not set}"
    log "INFO" "- LDAP_URI: ${LDAP_URI:-not set}"

    # Handle Push Mode setup
    if [ "${PUSH_MODE}" = "true" ]; then
        if [ -z "${LDAP_URI:-}" ]; then
            log_error "LDAP_URI not defined for push mode"
            exit 1
        fi

        verify_pushgateway || exit 1

        # Start fid-exporter
        "${SCRIPT_DIR}/run.sh" >> /dev/stdout &

        # Configure metrics push cron job
        echo "${PUSH_METRICS_CRON} ${SCRIPT_DIR}/push_metrics.sh" > "${CRONJOBS_DIR}/push_metrics_cronjob"
        supercronic "${CRONJOBS_DIR}/push_metrics_cronjob" &
    fi

    # Handle Fluentd setup
    if [ "${FLUENTD_ENABLE}" = "true" ]; then
        # Start configuration reloader
        "${SCRIPT_DIR}/fluentd_reloader.sh" &

        # Determine configuration type and start Fluentd
        if [ -n "${ELASTICSEARCH_HOST:-}" ]; then
            # Legacy configuration
            _tmp_conf="/tmp/fluent_legacy.conf"
            cp "/fluentd/etc/fluent.conf.template" "${_tmp_conf}"

            sed -i "s/ELASTICSEARCH_HOST/${ELASTICSEARCH_HOST}/" "${_tmp_conf}"
            sed -i "s/ELASTICSEARCH_PORT/${ELASTICSEARCH_HOST_PORT}/" "${_tmp_conf}"
            sed -i "s/ELASTICSEARCH_TYPE/${ELASTICSEARCH_TYPE}/" "${_tmp_conf}"
            sed -i "s/FID_CLUSTER_NAME/${JOB_NAME}/" "${_tmp_conf}"

            start_fluentd "${_tmp_conf}" || exit 1
        elif [ -f "/fluentd/etc/fluent.conf" ]; then
            # ConfigMap configuration
            start_fluentd "/fluentd/etc/fluent.conf" || exit 1
        else
            log_error "No valid Fluentd configuration found"
            exit 1
        fi
    fi

    log "INFO" "Initialization complete. Starting main process..."
    # Keep container running and maintain signal handling
    log "INFO" "==============================================================================="
    log "INFO" "All processes initialized. Keeping container running."
    log "INFO" "==============================================================================="
    exec tail -f /dev/null
}

# Execute main function
main
