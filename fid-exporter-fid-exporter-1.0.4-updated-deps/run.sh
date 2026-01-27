#!/bin/sh

set -e

# Only start if PUSH_MODE is true
if [ "${PUSH_MODE}" != "true" ]; then
    echo "PUSH_MODE is not enabled, skipping LDAP exporter startup"
    exit 0
fi

echo "DEBUG: Raw LDAP_URI value: '${LDAP_URI}'"

if [ -z "${LDAP_URI}" ]; then
    echo "ERROR: LDAP_URI is not set or empty"
    exit 1
fi

# Validate LDAP_URI format
if ! echo "${LDAP_URI}" | grep -qE '^ldaps?://'; then
    echo "ERROR: LDAP_URI must start with ldap:// or ldaps://"
    exit 1
fi

# Start the LDAP exporter
echo "Starting LDAP exporter with URI: ${LDAP_URI}"
/usr/local/bin/ldap_exporter \
    -ldap.uri "${LDAP_URI}" \
    -ldap.bind "${BIND_DN}" \
    -ldap.password "${BIND_PASSWORD}" \
    -ldap.tls.skip-verify=true &
