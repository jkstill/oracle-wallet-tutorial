#!/bin/bash
# t03-seps-orapki-secretstore.sh: SEPS built with "orapki secretstore" (23ai tools).
#
# orapki secretstore is the 23ai replacement for the mkstore credential commands.
# This test:
#   1. Creates a wallet with orapki (wallet password fed on stdin).
#   2. Adds credentials with "orapki secretstore create_credential".
#   3. Logs in to both databases with the 19c client and the 23ai client.
#   4. Checks list, view, modify, delete, and duplicate handling.
#   5. Checks that mkstore and orapki secretstore read each other's wallets.
#   6. Records two behaviors that matter for scripting:
#        - create_credential does not prompt for -password; without it, it prints "null".
#        - secretstore cannot use an auto-login-only wallet (no ewallet.p12).
#
# NOTE: because create_credential has no password prompt, this test must put
# DB_PASSWORD on the orapki command line, where "ps" can see it while it runs.
# Use mkstore (see t02) when that matters.

source "$(dirname "$0")/lib.sh"
need_db_password
use_home 23ai
new_work t03
W=$WORK/wallet

ss() { orapki secretstore "$@" -nologo 2>&1; }

section "create wallet with orapki (password on stdin)"
printf '%s\n%s\n' "$WALLET_PW" "$WALLET_PW" | orapki wallet create -wallet "$W" -auto_login -nologo >/dev/null 2>&1
expect_match "orapki wallet create -auto_login makes cwallet.sso" 'cwallet\.sso' "$(ls "$W")"

section "create_credential"
out=$(ss create_credential -wallet "$W" -pwd "$WALLET_PW" -connect_string db19 -username "$DB_USER" -password "$DB_PASSWORD")
expect_match "create_credential db19" 'successfully' "$out"
out=$(ss create_credential -wallet "$W" -pwd "$WALLET_PW" -connect_string db26 -username "$DB_USER" -password "$DB_PASSWORD")
expect_match "create_credential db26" 'successfully' "$out"

out=$(ss create_credential -wallet "$W" -pwd "$WALLET_PW" -connect_string db19 -username other -password 'Other#Pass1')
expect_match "duplicate connect string is refused" 'Credential already exists' "$out"

# Without -password there is no prompt: the tool prints "null" and stores nothing.
out=$(printf 'Secret#1\nSecret#1\n' | ss create_credential -wallet "$W" -pwd "$WALLET_PW" -connect_string nopw -username u1)
echo "without -password: $out"
list=$(ss list_credentials -wallet "$W" -pwd "$WALLET_PW")
expect_no_match "create_credential without -password stores nothing" 'nopw' "$list"

section "list and view"
echo "$list"
expect_match "list_credentials shows db19" "db19 $DB_USER" "$list"
expect_match "list_credentials shows db26" "db26 $DB_USER" "$list"
out=$(ss list_entries -wallet "$W" -pwd "$WALLET_PW")
expect_match "list_entries shows raw entries" 'oracle\.security\.client\.username1' "$out"
out=$(ss view_entry -wallet "$W" -pwd "$WALLET_PW" -alias oracle.security.client.username1)
echo "$out"
expect_match "view_entry shows a value" "username1 = $DB_USER" "$out"

section "log in with both clients"
write_tns "$WORK/tns" "$W" TRUE
for client in 19c 23ai; do
	use_home "$client"
	out=$(seps_login "$WORK/tns" db19); echo "$client client -> db19: $out"
	expect_match "$client client: /@db19 with orapki-built wallet" "USER=${DB_USER^^}" "$out"
	out=$(seps_login "$WORK/tns" db26); echo "$client client -> db26: $out"
	expect_match "$client client: /@db26 with orapki-built wallet" "USER=${DB_USER^^}" "$out"
done
use_home 23ai

section "interoperability with mkstore"
for tool_home in 19c 23ai; do
	use_home "$tool_home"
	out=$(printf '%s\n' "$WALLET_PW" | mkstore -wrl "$W" -listCredential -nologo 2>&1)
	expect_match "$tool_home mkstore reads the orapki secretstore wallet" "db26 $DB_USER" "$out"
done
use_home 23ai
mkstore_cred create "$W" mk_alias mk_user 'Mk#Pass123' >/dev/null
out=$(ss list_credentials -wallet "$W" -pwd "$WALLET_PW")
expect_match "orapki secretstore sees a credential added by mkstore" 'mk_alias mk_user' "$out"

section "modify and delete"
out=$(ss modify_credential -wallet "$W" -pwd "$WALLET_PW" -connect_string db19 -username "$DB_USER" -password 'Wrong#Pass1')
expect_match "modify_credential succeeds" 'successfully' "$out"
out=$(seps_login "$WORK/tns" db19)
expect_match "after storing a wrong password, /@db19 gives ORA-01017" 'ORA-01017' "$out"
ss modify_credential -wallet "$W" -pwd "$WALLET_PW" -connect_string db19 -username "$DB_USER" -password "$DB_PASSWORD" >/dev/null
out=$(seps_login "$WORK/tns" db19)
expect_match "after restoring the password, /@db19 works" "USER=${DB_USER^^}" "$out"

out=$(ss delete_credential -wallet "$W" -pwd "$WALLET_PW" -connect_string mk_alias)
expect_match "delete_credential succeeds" 'successfully' "$out"
out=$(ss list_credentials -wallet "$W" -pwd "$WALLET_PW")
expect_no_match "deleted credential is gone" 'mk_alias' "$out"

section "auto-login-only wallet"
orapki wallet create -wallet "$WORK/alo" -auto_login_only -nologo >/dev/null 2>&1
ls "$WORK/alo" | tr '\n' ' '; echo
out=$(ss create_credential -wallet "$WORK/alo" -pwd "$WALLET_PW" -connect_string a1 -username u1 -password 'S#1abcdef')
echo "$out"
expect_match "secretstore cannot use an auto-login-only wallet (needs ewallet.p12)" 'ewallet\.p12.*No such file' "$out"

summary
