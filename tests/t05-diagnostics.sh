#!/bin/bash
# t05-diagnostics.sh: the troubleshooting techniques from tutorial section 8.
#
# Runs with the 19c client and the 23ai client against the 26ai database:
#   1. tnsping reports which sqlnet.ora it used.
#   2. strace shows exactly which network files and wallet files a login opens.
#   3. A login works with cwallet.sso alone (ewallet.p12 moved away).
#   4. Oracle Net client tracing: TRACE_DIRECTORY_CLIENT is ignored while ADR
#      is enabled, and honored with DIAG_ADR_ENABLED = OFF.
#
# Needs: DB_PASSWORD (or a prompt), strace, network access to DB26.

source "$(dirname "$0")/lib.sh"
need_db_password

for h in 19c 23ai; do
	use_home "$h"
	new_work "t05-$h"
	W=$WORK/wallet
	mkstore_create "$W" >/dev/null
	mkstore_cred create "$W" db26 "$DB_USER" "$DB_PASSWORD" >/dev/null
	write_tns "$WORK/tns" "$W" TRUE

	section "$h: tnsping"
	out=$(TNS_ADMIN=$WORK/tns tnsping db26 2>&1)
	echo "$out" | grep -A1 'Used parameter files'
	expect_match "$h: tnsping names the sqlnet.ora in use" "Used parameter files:[[:space:]]*$WORK/tns/sqlnet.ora" "$(tr '\n' ' ' <<<"$out")"
	expect_match "$h: tnsping reaches the listener" '^OK \(' "$out"

	section "$h: strace a SEPS login"
	TNS_ADMIN=$WORK/tns strace -f -e trace=open,openat -o "$WORK/strace.out" \
		sqlplus -L -S /@db26 </dev/null >/dev/null 2>&1
	opened=$(grep -E 'sqlnet\.ora|tnsnames\.ora|ewallet|cwallet' "$WORK/strace.out" | grep -v ENOENT |
		sed -E 's/.*openat\([^"]*"([^"]+)".*/\1/' | sort -u)
	echo "$opened"
	expect_match "$h: login reads the TNS_ADMIN sqlnet.ora" "$WORK/tns/sqlnet.ora" "$opened"
	expect_match "$h: login reads the TNS_ADMIN tnsnames.ora" "$WORK/tns/tnsnames.ora" "$opened"
	expect_match "$h: login opens cwallet.sso" "$W/cwallet.sso" "$opened"
	expect_match "$h: login also opens ewallet.p12 when present" "$W/ewallet.p12" "$opened"
	if grep -q '\.tnsnames\.ora' <<<"$opened"; then
		echo "note: the client also read a per-user ~/.tnsnames.ora"
	fi

	section "$h: login with cwallet.sso only"
	mv "$W/ewallet.p12" "$WORK/ewallet.p12.save"
	out=$(seps_login "$WORK/tns" db26)
	expect_match "$h: SEPS login works without ewallet.p12" "USER=${DB_USER^^}" "$out"
	mv "$WORK/ewallet.p12.save" "$W/ewallet.p12"

	section "$h: client tracing"
	mkdir -p "$WORK/trc"
	cat >>"$WORK/tns/sqlnet.ora" <<-EOF
		TRACE_LEVEL_CLIENT = 16
		TRACE_DIRECTORY_CLIENT = $WORK/trc
		TRACE_FILE_CLIENT = cli
	EOF
	seps_login "$WORK/tns" db26 >/dev/null
	n=$(find "$WORK/trc" -type f | wc -l)
	expect_match "$h: with ADR enabled, TRACE_DIRECTORY_CLIENT gets no trace files" '^0$' "$n"

	echo "DIAG_ADR_ENABLED = OFF" >>"$WORK/tns/sqlnet.ora"
	seps_login "$WORK/tns" db26 >/dev/null
	trc=$(find "$WORK/trc" -type f -name 'cli*.trc' | head -1)
	expect_match "$h: with DIAG_ADR_ENABLED = OFF, a trace file is written" 'cli.*\.trc' "$trc"
	if [[ -n $trc ]]; then
		out=$(grep -i 'WALLET_LOCATION' "$trc" | head -1)
		expect_match "$h: trace shows the WALLET_LOCATION in effect" "$W" "$out"
	fi
done

summary
