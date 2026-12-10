#!/bin/bash
# t06-wallet-location.sh: where the client looks for a SEPS wallet.
#
# The tutorial (section 5.5) says that from 19c the wallet can be named in the
# connect string instead of sqlnet.ora. This test checks that for SEPS logins:
#   1. EZConnect Plus "?wallet_location=<dir>" with no WALLET_LOCATION in sqlnet.ora.
#   2. tnsnames.ora (SECURITY = (MY_WALLET_DIRECTORY = <dir>)) with no
#      WALLET_LOCATION in sqlnet.ora.
#   3. A plain alias with no wallet location anywhere (control case).
#   4. An EZConnect string stored as the credential key, with WALLET_LOCATION
#      in sqlnet.ora.
#
# Result on this system: 1, 2 and 3 fail with ORA-12578 on both clients, so
# for SEPS the wallet must be named in sqlnet.ora. These connect-string
# parameters may still apply to TCPS, which could not be tested here.
#
# Needs: DB_PASSWORD (or a prompt), network access to DB26.

source "$(dirname "$0")/lib.sh"
need_db_password

for h in 19c 23ai; do
	use_home "$h"
	new_work "t06-$h"
	W=$WORK/wallet
	EZ="$DB26?wallet_location=$W"

	mkstore_create "$W" >/dev/null
	# Store a credential under every connect string this test will use.
	for cs in db26 db26sec "$EZ" "$DB26"; do
		mkstore_cred create "$W" "$cs" "$DB_USER" "$DB_PASSWORD" >/dev/null
	done

	# Network files with SQLNET.WALLET_OVERRIDE but no WALLET_LOCATION.
	mkdir -p "$WORK/tns_nowl"
	echo "SQLNET.WALLET_OVERRIDE = TRUE" >"$WORK/tns_nowl/sqlnet.ora"
	{
		tns_entry db26 "$DB26"
		echo "db26sec = (DESCRIPTION = (ADDRESS = (PROTOCOL = TCP)(HOST = ${DB26%%/*})(PORT = 1521))"
		echo "  (CONNECT_DATA = (SERVICE_NAME = ${DB26#*/}))"
		echo "  (SECURITY = (MY_WALLET_DIRECTORY = $W)))"
	} >"$WORK/tns_nowl/tnsnames.ora"

	section "$h: wallet named only in the connect string"
	out=$(seps_login "$WORK/tns_nowl" "$EZ"); echo "EZConnect ?wallet_location: $(grep -E 'USER=|ORA-' <<<"$out")"
	expect_match "$h: EZConnect ?wallet_location= is not used for SEPS (ORA-12578)" 'ORA-12578' "$out"

	out=$(seps_login "$WORK/tns_nowl" db26sec); echo "SECURITY MY_WALLET_DIRECTORY: $(grep -E 'USER=|ORA-' <<<"$out")"
	expect_match "$h: SECURITY MY_WALLET_DIRECTORY is not used for SEPS (ORA-12578)" 'ORA-12578' "$out"

	out=$(seps_login "$WORK/tns_nowl" db26); echo "no wallet location at all: $(grep -E 'USER=|ORA-' <<<"$out")"
	expect_match "$h: no wallet location anywhere gives ORA-12578" 'ORA-12578' "$out"

	section "$h: wallet named in sqlnet.ora"
	write_tns "$WORK/tns" "$W" TRUE
	out=$(seps_login "$WORK/tns" "$DB26"); echo "/@$DB26: $out"
	expect_match "$h: an EZConnect string stored as the credential key works" "USER=${DB_USER^^}" "$out"
done

summary
