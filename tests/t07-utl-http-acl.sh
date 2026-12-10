#!/bin/bash
# t07-utl-http-acl.sh: outbound HTTPS from PL/SQL, as far as an ordinary user can test it.
#
# Walkthrough 6.4 needs a DBA (for the network ACL) and a wallet on the
# database server, neither of which is available to this test. What it can
# check, on both databases, is the first error a user hits:
#   - Without a network ACL, UTL_HTTP fails with ORA-29273 wrapping ORA-24247.
#     The ACL check happens before any wallet is used.
#
# It also records that UTL_HTTP.SET_WALLET('system:') raises no error on
# either release. That is NOT proof that 'system:' works: SET_WALLET does not
# validate the wallet until a request is made, and the request is blocked by
# the ACL first.
#
# Needs: DB_PASSWORD (or a prompt), network access to DB19 and DB26.

source "$(dirname "$0")/lib.sh"
need_db_password
use_home 19c
new_work t07
mkstore_create "$WORK/wallet" >/dev/null
mkstore_cred create "$WORK/wallet" db19 "$DB_USER" "$DB_PASSWORD" >/dev/null
mkstore_cred create "$WORK/wallet" db26 "$DB_USER" "$DB_PASSWORD" >/dev/null
write_tns "$WORK/tns" "$WORK/wallet" TRUE

for a in db19 db26; do
	section "$a: UTL_HTTP without a network ACL"
	out=$(TNS_ADMIN=$WORK/tns sqlplus -L -S "/@$a" <<-'EOF' 2>&1
		set serveroutput on feedback off heading off
		select 'ACL grants visible: ' || count(*) from user_network_acl_privileges;
		declare
		  r varchar2(100);
		begin
		  r := utl_http.request('https://www.oracle.com/');
		exception when others then
		  dbms_output.put_line(sqlerrm);
		  dbms_output.put_line(utl_http.get_detailed_sqlerrm);
		end;
		/
		begin
		  utl_http.set_wallet('system:');
		  dbms_output.put_line('SET_WALLET system: raised no error');
		exception when others then
		  dbms_output.put_line('SET_WALLET system: ' || sqlerrm);
		end;
		/
		exit
	EOF
	)
	echo "$out" | grep -v '^$'
	expect_match "$a: UTL_HTTP.REQUEST fails with ORA-29273" 'ORA-29273' "$out"
	expect_match "$a: the detailed error is ORA-24247 (no ACL)" 'ORA-24247' "$out"
done

summary
