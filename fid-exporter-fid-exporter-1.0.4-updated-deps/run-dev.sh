go generate
go build
./ldap_exporter -ldap.uri "$LDAP_URI" -ldap.bind "$BIND_DN" -ldap.password "$BIND_PASSWORD"