#!/bin/bash
# t02-seps-mkstore.sh: Secure External Password Store (SEPS) built with mkstore.
#
# Runs once with the 19c tools and once with the 23ai tools. Each run:
#   1. Creates a wallet with "mkstore -create" (passwords fed on stdin).
#   2. Stores credentials for aliases db19 and db26.
#   3. Logs in to both databases with "sqlplus /@alias".
#   4. Checks the failure cases listed in the tutorial's troubleshooting table.
#   5. Checks password rotation with -modifyCredential, and -deleteCredential.
#
# Needs: DB_PASSWORD (or a prompt), network access to DB19 and DB26.

source "$(dirname "$0")/lib.sh"
need_db_password

for h in 19c 23ai; do
	use_home "$h"
	new_work "t02-$h"
	W=$WORK/wallet

	section "$h: create wallet with mkstore -create"
	mkstore_create "$W" >/dev/null
	files=$(ls "$W")
	echo "$files" | tr '\n' ' '; echo
	expect_match "$h: mkstore -create makes ewallet.p12" 'ewallet\.p12' "$files"
	expect_match "$h: mkstore -create also makes cwallet.sso (auto-login)" 'cwallet\.sso' "$files"
	perms=$(stat -c '%a %n' "$W"/ewallet.p12 "$W"/cwallet.sso)
	expect_match "$h: wallet files are mode 600" '^600 .*ewallet' "$perms"

	section "$h: add credentials"
	mkstore_cred create "$W" db19 "$DB_USER" "$DB_PASSWORD" >/dev/null
	mkstore_cred create "$W" db26 "$DB_USER" "$DB_PASSWORD" >/dev/null
	list=$(printf '%s\n' "$WALLET_PW" | mkstore -wrl "$W" -listCredential -nologo 2>&1)
	echo "$list" | grep -E '^[0-9]+:'
	expect_match "$h: -listCredential shows db19" "db19 $DB_USER" "$list"
	expect_match "$h: -listCredential shows db26" "db26 $DB_USER" "$list"
	expect_no_match "$h: -listCredential does not show the password" "$DB_PASSWORD" "$list"

	dup=$(mkstore_cred create "$W" db19 other_user "$DB_PASSWORD")
	expect_match "$h: a second credential for the same alias is refused" 'Credential already exists' "$dup"

	raw=$(printf '%s\n' "$WALLET_PW" | mkstore -wrl "$W" -list -nologo 2>&1)
	expect_match "$h: -list shows raw entry names" 'oracle\.security\.client\.password1' "$raw"

	section "$h: log in with /@alias"
	write_tns "$WORK/tns" "$W" TRUE
	out=$(seps_login "$WORK/tns" db19); echo "$out"
	expect_match "$h: /@db19 logs in as $DB_USER (19c database)" "USER=${DB_USER^^} VERSION=19\." "$out"
	out=$(seps_login "$WORK/tns" db26); echo "$out"
	expect_match "$h: /@db26 logs in as $DB_USER (26ai database, 23.26)" "USER=${DB_USER^^} VERSION=23\.26" "$out"
	out=$(seps_login "$WORK/tns" DB19)
	expect_match "$h: alias match ignores case (/@DB19 works)" "USER=${DB_USER^^}" "$out"

	section "$h: failure cases"
	write_tns "$WORK/tns_none" "$W" NONE
	out=$(seps_login "$WORK/tns_none" db19)
	expect_match "$h: no SQLNET.WALLET_OVERRIDE gives ORA-01017" 'ORA-01017' "$out"

	write_tns "$WORK/tns_false" "$W" FALSE
	out=$(seps_login "$WORK/tns_false" db19)
	expect_match "$h: SQLNET.WALLET_OVERRIDE = FALSE gives ORA-01017" 'ORA-01017' "$out"

	write_tns "$WORK/tns_bad" "$WORK/no_such_dir" TRUE
	out=$(seps_login "$WORK/tns_bad" db19)
	expect_match "$h: missing wallet directory gives ORA-12578" 'ORA-12578' "$out"

	out=$(seps_login "$WORK/tns" nosuch)
	expect_match "$h: alias not in tnsnames.ora gives ORA-12154" 'ORA-12154' "$out"

	# An alias that resolves in tnsnames.ora but has no credential in the wallet.
	tns_entry dbx "$DB26" >>"$WORK/tns/tnsnames.ora"
	out=$(seps_login "$WORK/tns" dbx)
	expect_match "$h: alias with no wallet credential gives ORA-01017" 'ORA-01017' "$out"

	# The wallet matches on the literal connect string, so an EZConnect string
	# for the same database does not find the db26 credential.
	out=$(seps_login "$WORK/tns" "$DB26")
	expect_match "$h: EZConnect string not stored in wallet gives ORA-01017" 'ORA-01017' "$out"

	section "$h: stale password, then rotate with -modifyCredential"
	mkstore_cred modify "$W" db19 "$DB_USER" 'Wrong#Pass1' >/dev/null
	out=$(seps_login "$WORK/tns" db19)
	expect_match "$h: wrong stored password gives ORA-01017" 'ORA-01017' "$out"
	mkstore_cred modify "$W" db19 "$DB_USER" "$DB_PASSWORD" >/dev/null
	out=$(seps_login "$WORK/tns" db19)
	expect_match "$h: -modifyCredential with the right password fixes the login" "USER=${DB_USER^^}" "$out"

	section "$h: password-only wallet (no cwallet.sso)"
	cp -p "$W/cwallet.sso" "$WORK/cwallet.sso.save"
	rm -f "$W/cwallet.sso"
	out=$(seps_login "$WORK/tns" db19); echo "$out" | grep -E 'ORA-|USER='
	expect_match "$h: SEPS needs cwallet.sso; without it the login fails" 'ORA-' "$out"
	cp -p "$WORK/cwallet.sso.save" "$W/cwallet.sso"

	section "$h: -deleteCredential"
	printf '%s\n' "$WALLET_PW" | mkstore -wrl "$W" -deleteCredential db26 -nologo >/dev/null 2>&1
	list=$(printf '%s\n' "$WALLET_PW" | mkstore -wrl "$W" -listCredential -nologo 2>&1)
	expect_no_match "$h: db26 credential is gone after -deleteCredential" 'db26' "$list"
	out=$(seps_login "$WORK/tns" db26)
	expect_match "$h: /@db26 now fails with ORA-01017" 'ORA-01017' "$out"
done

summary
