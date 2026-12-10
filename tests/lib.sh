#!/bin/bash
# lib.sh: shared settings and helper functions for the Oracle wallet tests.
#
# Source this file from each test script; do not run it directly.
#
# Settings can be overridden with environment variables before running a test:
#   HOME_19C      Oracle Home holding the 19c tools  (default /u01/app/oracle/product/19c)
#   HOME_23AI     Oracle Home holding the 23ai tools (default /opt/oracle/product/23ai/dbhomeFree)
#   DB19          EZConnect string for the 19c database
#   DB26          EZConnect string for the 26ai database
#   DB_USER       Database user stored in the test wallets (default scott)
#   DB_PASSWORD   Password for DB_USER. If unset, you are prompted once.
#   WALLET_PW     Password for the throwaway test wallets.
#
# The database password is never placed on a command line; it is passed to
# mkstore and sqlplus on standard input, so it does not appear in "ps" output.

HOME_19C=${HOME_19C:-/u01/app/oracle/product/19c}
HOME_23AI=${HOME_23AI:-/opt/oracle/product/23ai/dbhomeFree}
DB19=${DB19:-db19host.example.com/pdb1.example.com}
DB26=${DB26:-db26host.example.com/pdb1.example.com}
DB_USER=${DB_USER:-scott}

# Throwaway password for test wallets only. It meets the orapki rule:
# 8+ characters, letters plus numbers or special characters.
WALLET_PW=${WALLET_PW:-Test#Wallet1}

TESTS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
WORK_ROOT=$TESTS_DIR/work

# Keep the user's SQL*Plus login scripts and environment out of the tests.
unset SQLPATH ORACLE_PATH TNS_ADMIN TWO_TASK

PASS_COUNT=0
FAIL_COUNT=0

# Ask for the database password once, unless DB_PASSWORD is already set.
need_db_password() {
	if [[ -z ${DB_PASSWORD:-} ]]; then
		read -rs -p "Password for database user $DB_USER: " DB_PASSWORD
		echo
	fi
}

# use_home 19c|23ai: point ORACLE_HOME, PATH and LD_LIBRARY_PATH at one home.
use_home() {
	case $1 in
		19c)  ORACLE_HOME=$HOME_19C ;;
		23ai) ORACLE_HOME=$HOME_23AI ;;
		*)    echo "use_home: unknown home '$1'" >&2; return 1 ;;
	esac
	export ORACLE_HOME
	export PATH=$ORACLE_HOME/bin:/usr/bin:/bin
	export LD_LIBRARY_PATH=$ORACLE_HOME/lib
}

# new_work <name>: create an empty work directory and cd into it.
new_work() {
	WORK=$WORK_ROOT/$1
	rm -rf "$WORK"
	mkdir -p "$WORK"
	chmod 700 "$WORK"
	cd "$WORK" || exit 1
}

# Section and result reporting.
section() { printf '\n==== %s\n' "$*"; }

pass() { PASS_COUNT=$((PASS_COUNT + 1)); printf 'PASS: %s\n' "$*"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); printf 'FAIL: %s\n' "$*"; }

# expect_match <description> <regex> <text>: pass if text matches regex.
expect_match() {
	if grep -Eq -- "$2" <<<"$3"; then
		pass "$1"
	else
		fail "$1 (expected /$2/)"
		printf '      got: %s\n' "$(head -5 <<<"$3" | tr '\n' ' ')"
	fi
}

# expect_no_match <description> <regex> <text>: pass if text does NOT match.
expect_no_match() {
	if grep -Eq -- "$2" <<<"$3"; then
		fail "$1 (did not expect /$2/)"
		printf '      got: %s\n' "$(head -5 <<<"$3" | tr '\n' ' ')"
	else
		pass "$1"
	fi
}

summary() {
	printf '\n---- %s: %d passed, %d failed\n' "$(basename "$0")" "$PASS_COUNT" "$FAIL_COUNT"
	[[ $FAIL_COUNT -eq 0 ]]
}

# write_tns <dir> <wallet_dir> <override TRUE|FALSE|NONE>
# Creates sqlnet.ora and tnsnames.ora in <dir>. Aliases db19 and db26 point
# at the two test databases. NONE leaves SQLNET.WALLET_OVERRIDE out entirely.
write_tns() {
	local dir=$1 wallet=$2 override=$3
	mkdir -p "$dir"
	{
		echo "WALLET_LOCATION ="
		echo "  (SOURCE = (METHOD = FILE)"
		echo "    (METHOD_DATA = (DIRECTORY = $wallet)))"
		[[ $override != NONE ]] && echo "SQLNET.WALLET_OVERRIDE = $override"
	} >"$dir/sqlnet.ora"
	{
		tns_entry db19 "$DB19"
		tns_entry db26 "$DB26"
	} >"$dir/tnsnames.ora"
}

# tns_entry <alias> <host/service>: print a tnsnames.ora entry for an EZConnect string.
tns_entry() {
	local alias=$1 host=${2%%/*} svc=${2#*/}
	echo "$alias = (DESCRIPTION = (ADDRESS = (PROTOCOL = TCP)(HOST = $host)(PORT = 1521))"
	echo "  (CONNECT_DATA = (SERVICE_NAME = $svc)))"
}

# mkstore_create <wallet_dir>: create a wallet with mkstore, password on stdin.
mkstore_create() {
	printf '%s\n%s\n' "$WALLET_PW" "$WALLET_PW" | mkstore -wrl "$1" -create -nologo 2>&1
}

# mkstore_cred <create|modify> <wallet_dir> <alias> <user> <db_password>
# mkstore prompts in this order: secret, secret again, wallet password.
mkstore_cred() {
	local verb=$1 wallet=$2 alias=$3 user=$4 secret=$5
	local opt=-createCredential
	[[ $verb == modify ]] && opt=-modifyCredential
	printf '%s\n%s\n%s\n' "$secret" "$secret" "$WALLET_PW" |
		mkstore -wrl "$wallet" "$opt" "$alias" "$user" -nologo 2>&1
}

# seps_login <tns_admin_dir> <connect_string>: log in with /@connect_string
# and print the session user and database version. Output includes any
# ORA- error. -L means "one attempt only", so a failed login does not hang.
seps_login() {
	TNS_ADMIN=$1 sqlplus -L -S "/@$2" <<-'EOF' 2>&1
		set heading off feedback off pagesize 0
		select 'USER=' || user || ' VERSION=' || version_full from product_component_version where rownum = 1;
		exit
	EOF
}
