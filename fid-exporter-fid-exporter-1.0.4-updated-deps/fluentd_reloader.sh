#!/bin/sh

# ===========================================================
# Fluentd Configuration Reloader
# ===========================================================
# This script monitors the Fluentd configuration file for changes
# and sends a USR2 signal to reload Fluentd when changes are detected.

# Default values for environment variables
: "${FLUENTD_CONF:=/fluentd/etc/fluent.conf}"
: "${FLUENTD_PID:=/fluentd/log/fluentd.pid}"
: "${CHECK_INTERVAL:=60}"
: "${MAX_RELOAD_ATTEMPTS:=3}"
: "${RELOAD_RETRY_DELAY:=5}"

# Function to log messages with timestamp and level
log() {
    _level="$1"
    _message="$2"
    printf "[%s] [%s] %s\n" "$(date '+%Y-%m-%d %H:%M:%S')" "${_level}" "${_message}"
}

# Get MD5 hash of a file
get_file_hash() {
    if [ ! -f "$1" ]; then
        log "ERROR" "File '$1' does not exist."
        return 1
    fi
    md5sum "$1" | awk '{ print $1 }'
}

# Validate Fluentd configuration before reload
validate_config() {
    _config_file="$1"
    log "INFO" "Validating Fluentd configuration at '$_config_file'"

    # Capture both stdout and stderr from the dry-run command
    _output=$(bundle exec fluentd --dry-run --config "$_config_file" 2>&1)
    _exit_code=$?

    if [ ${_exit_code} -ne 0 ]; then
        log "ERROR" "Configuration validation failed for '$_config_file'. Error output: $_output"
        return 1
    fi

    log "INFO" "Configuration validation successful."
    return 0
}

# Reload Fluentd by sending USR2 signal
reload_fluentd() {
    _config_file="$1"

    # First validate the configuration
    validate_config "$_config_file" || return 1

    if [ ! -f "${FLUENTD_PID}" ]; then
        log "ERROR" "Fluentd PID file not found at '${FLUENTD_PID}'. Cannot reload."
        return 1
    fi

    _pid=$(cat "${FLUENTD_PID}")

    if ! kill -0 "$_pid" 2>/dev/null; then
        log "ERROR" "Fluentd process (PID: $_pid) not running. Cannot reload."
        return 1
    fi

    log "INFO" "Reloading Fluentd (PID: $_pid)"

    _attempt=1
    while [ $_attempt -le "${MAX_RELOAD_ATTEMPTS}" ]; do
        log "INFO" "Reload attempt $_attempt of ${MAX_RELOAD_ATTEMPTS}"

        if kill -USR2 "$_pid" 2>/dev/null; then
            # Wait briefly to see if reload succeeds
            sleep 2

            if kill -0 "$_pid" 2>/dev/null; then
                log "INFO" "Successfully reloaded Fluentd (PID: $_pid)"
                return 0
            else
                log "ERROR" "Fluentd process no longer running after reload attempt $_attempt."
                return 1
            fi
        else
            # Capture error if sending signal fails
            log "ERROR" "Failed to send USR2 signal to Fluentd (PID: $_pid) on attempt $_attempt."
        fi

        sleep "${RELOAD_RETRY_DELAY}"
        _attempt=$((_attempt + 1))
    done

    log "ERROR" "Failed to reload Fluentd after ${MAX_RELOAD_ATTEMPTS} attempts."
    return 1
}

# Function to verify Fluentd is still running
check_fluentd_running() {
    if [ ! -f "${FLUENTD_PID}" ]; then
        log "ERROR" "Fluentd PID file not found at '${FLUENTD_PID}'."
        return 1
    fi

    _pid=$(cat "${FLUENTD_PID}")

    if ! kill -0 "$_pid" 2>/dev/null; then
        log "ERROR" "Fluentd process (PID: $_pid) is not running."
        return 1
    fi

    return 0
}

# Main process
main() {
    log "INFO" "Starting Fluentd configuration reloader"
    log "INFO" "Monitoring configuration file: ${FLUENTD_CONF}"
    log "INFO" "Check interval: ${CHECK_INTERVAL} seconds"

    # Wait for Fluentd to start before beginning monitoring
    _timeout=60
    _counter=0

    while [ $_counter -lt $_timeout ]; do
        if check_fluentd_running; then
            break
        fi
        sleep 1
        _counter=$((_counter + 1))
    done

    if ! check_fluentd_running; then
        log "ERROR" "Fluentd not running after ${_timeout}s. Exiting reloader."
        exit 1
    fi

    # Get initial config hash
    _last_hash=$(get_file_hash "${FLUENTD_CONF}") || {
        log "ERROR" "Failed to compute initial hash of '${FLUENTD_CONF}'. Exiting."
        exit 1
    }

    _last_check_time=$(date +%s)

    # Main monitoring loop
    while true; do
        sleep 10

        # Verify Fluentd is still running
        if ! check_fluentd_running; then
            log "WARN" "Fluentd process is not running. Waiting for it to restart..."
            sleep 30
            continue
        fi

        # Check if it's time to verify the config
        _current_time=$(date +%s)

        if [ $((_current_time - _last_check_time)) -ge "${CHECK_INTERVAL}" ]; then
            log "DEBUG" "Checking for configuration changes"

            # Get current config hash
            _new_hash=$(get_file_hash "${FLUENTD_CONF}") || {
                log "ERROR" "Failed to compute hash of '${FLUENTD_CONF}'. Skipping check."
                _last_check_time=$_current_time
                continue
            }

            # Check if configuration has changed
            if [ "$_new_hash" != "$_last_hash" ]; then
                log "INFO" "Configuration file changed. Triggering reload."

                if reload_fluentd "${FLUENTD_CONF}"; then
                    _last_hash="$_new_hash"
                    log "INFO" "Reload completed successfully."
                else
                    log "ERROR" "Reload failed. Will retry on next check."
                fi
            else
                log "DEBUG" "No configuration changes detected."
            fi

            _last_check_time=$_current_time
        fi
    done
}

# Run the main process
main
