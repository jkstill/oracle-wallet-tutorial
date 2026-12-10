#!/bin/bash
# t04-pki-certificates.sh: orapki wallet and certificate operations.
#
# Runs with the 19c tools and the 23ai tools. Builds the same private CA chain
# as tutorial walkthrough 6.3 (root CA, server wallet, client wallet) and
# checks the orapki behaviors the tutorial describes:
#   - wallet password rules (PKI-01002)
#   - wallet file sets for -auto_login, -auto_login_local, -auto_login_only
#   - key pair + CSR, signing with "orapki cert create", installing the cert
#   - serial numbers: default 0, -serial_num, -serial_file
#   - display -complete has no expiry date; "cert display -summary" does
#   - import_pkcs12 of an OpenSSL key and certificate
#   - change_pwd
# Needs no database. Needs openssl.

source "$(dirname "$0")/lib.sh"
P=$WALLET_PW

for h in 19c 23ai; do
	use_home "$h"
	new_work "t04-$h"
	o() { orapki "$@" -nologo 2>&1; }

	section "$h: password rules and wallet types"
	out=$(o wallet create -wallet weak -pwd abc)
	expect_match "$h: short password rejected with PKI-01002" 'PKI-01002' "$out"

	o wallet create -wallet pw_only -pwd "$P" >/dev/null
	o wallet create -wallet auto -pwd "$P" -auto_login >/dev/null
	o wallet create -wallet local -pwd "$P" -auto_login_local >/dev/null
	o wallet create -wallet alo -auto_login_only >/dev/null
	for d in pw_only auto local alo; do printf '  %-8s %s\n' "$d:" "$(ls $d | tr '\n' ' ')"; done
	expect_no_match "$h: password-only wallet has no cwallet.sso" 'cwallet\.sso' "$(ls pw_only)"
	expect_match "$h: -auto_login wallet has cwallet.sso" 'cwallet\.sso' "$(ls auto)"
	expect_match "$h: -auto_login_local wallet has cwallet.sso" 'cwallet\.sso' "$(ls local)"
	expect_no_match "$h: -auto_login_only wallet has no ewallet.p12" 'ewallet\.p12' "$(ls alo)"
	out=$(o wallet display -wallet pw_only -pwd "$P")
	expect_match "$h: new wallet has no trusted certificates" 'Trusted Certificates:[[:space:]]*$' "$out"

	section "$h: root CA"
	ROOT_DN="CN=Test Root CA,O=Example,C=US"
	o wallet create -wallet ca -pwd "$P" >/dev/null
	out=$(o wallet add -wallet ca -dn "$ROOT_DN" -keysize 2048 -self_signed -validity 3650 \
		-sign_alg sha256 -addext_basic_cons CA -pwd "$P")
	expect_match "$h: self-signed root CA created" 'successfully' "$out"
	o wallet export -wallet ca -dn "$ROOT_DN" -cert ca/rootCA.crt -pwd "$P" >/dev/null
	out=$(openssl x509 -in ca/rootCA.crt -noout -text)
	expect_match "$h: root CA has basicConstraints CA:TRUE" 'CA:TRUE' "$out"

	section "$h: server key pair, CSR, signing"
	SRV_DN="CN=dbhost01.example.com,O=Example,C=US"
	o wallet create -wallet server -pwd "$P" -auto_login >/dev/null
	o wallet add -wallet server -dn "$SRV_DN" -keysize 2048 -sign_alg sha256 \
		-addext_san DNS:dbhost01.example.com -pwd "$P" >/dev/null
	out=$(o wallet display -wallet server)
	expect_match "$h: pending request appears under Requested Certificates" 'Requested Certificates:[[:space:]]*Subject:[[:space:]]*CN=dbhost01' "$(tr '\n' ' ' <<<"$out")"
	o wallet export -wallet server -dn "$SRV_DN" -request server/server.csr -pwd "$P" >/dev/null
	expect_match "$h: CSR exported" 'BEGIN NEW CERTIFICATE REQUEST|BEGIN CERTIFICATE REQUEST' "$(cat server/server.csr)"

	# Default serial number: no -serial_num and no -serial_file.
	o cert create -wallet ca -request server/server.csr -cert server/default.crt -validity 825 -sign_alg sha256 -pwd "$P" >/dev/null
	out=$(openssl x509 -in server/default.crt -noout -serial)
	expect_match "$h: without a serial option the serial number is 0" 'serial=0+$' "$out"

	# -serial_num takes a decimal number.
	o cert create -wallet ca -request server/server.csr -cert server/num.crt -validity 825 -serial_num 4242 -pwd "$P" >/dev/null
	out=$(openssl x509 -in server/num.crt -noout -serial)
	expect_match "$h: -serial_num 4242 gives serial 0x1092" 'serial=1092' "$out"

	# -serial_file must already exist and hold a decimal number. orapki adds 1,
	# uses that as the serial, and writes it back. A missing file gives a
	# misleading "directory does not exist" error.
	out=$(o cert create -wallet ca -request server/server.csr -cert server/x.crt -validity 825 -serial_file "$WORK/ca/missing.txt" -pwd "$P")
	expect_match "$h: missing -serial_file gives PKI-02006" 'PKI-02006' "$out"
	echo 1000 >ca/serial.txt
	o cert create -wallet ca -request server/server.csr -cert server/server.crt -validity 825 -sign_alg sha256 -serial_file "$WORK/ca/serial.txt" -pwd "$P" >/dev/null
	out=$(openssl x509 -in server/server.crt -noout -serial)
	expect_match "$h: -serial_file holding 1000 gives serial 1001 (0x3E9)" 'serial=0?3E9' "$out"
	expect_match "$h: -serial_file is updated to 1001" '^1001' "$(cat ca/serial.txt)"

	section "$h: install certificates"
	# The tutorial originally said the CA must be trusted before the user cert
	# can be added. Testing showed orapki accepts the user cert first (it
	# matches the pending request), so this records the actual behavior.
	# Add the root first anyway: without it the wallet has no chain to present.
	out=$(o wallet add -wallet server -user_cert -cert server/server.crt -pwd "$P")
	echo "user_cert with no trusted root: $out"
	expect_match "$h: orapki accepts the user cert before its CA is trusted" 'successfully' "$out"
	out=$(o wallet add -wallet server -user_cert -cert server/server.crt -pwd "$P")
	expect_match "$h: adding the same user cert again gives PKI-04004" 'PKI-04004' "$out"
	out=$(o wallet add -wallet server -trusted_cert -cert ca/rootCA.crt -pwd "$P")
	expect_match "$h: root CA added as trusted cert" 'successfully' "$out"
	out=$(o wallet display -wallet server); echo "$out"
	expect_match "$h: server wallet lists the user cert" 'User Certificates:[[:space:]]*Subject:[[:space:]]*CN=dbhost01' "$(tr '\n' ' ' <<<"$out")"
	expect_match "$h: request is gone once its cert is installed" 'Requested Certificates:[[:space:]]*User Certificates:' "$(tr '\n' ' ' <<<"$out")"

	o wallet create -wallet client -pwd "$P" -auto_login >/dev/null
	o wallet add -wallet client -trusted_cert -cert ca/rootCA.crt -pwd "$P" >/dev/null
	out=$(o wallet display -wallet client)
	expect_match "$h: client wallet trusts the root CA" 'Trusted Certificates:[[:space:]]*Subject:[[:space:]]*CN=Test Root CA' "$(tr '\n' ' ' <<<"$out")"

	section "$h: expiry dates"
	out=$(o wallet display -wallet server -complete)
	expect_no_match "$h: wallet display -complete shows no expiry date" 'Valid|notAfter|Expir' "$out"
	if [[ $h == 23ai ]]; then
		out=$(o wallet display -wallet server -details)
		echo "$out" | head -8
		expect_no_match "23ai: wallet display -details shows no expiry date either" 'Valid|notAfter|Expir' "$out"
	fi
	o wallet export -wallet server -dn "$SRV_DN" -cert exported.crt >/dev/null
	out=$(o cert display -cert exported.crt -summary); echo "$out"
	expect_match "$h: cert display -summary shows Valid Until" 'Valid Until:' "$out"

	section "$h: import an OpenSSL PKCS#12 file"
	openssl req -x509 -newkey rsa:2048 -nodes -keyout app.key -out app.crt -days 30 \
		-subj "/CN=app01.example.com" 2>/dev/null
	openssl pkcs12 -export -inkey app.key -in app.crt -out app.p12 -passout pass:P12#Pass1
	o wallet create -wallet imported -pwd "$P" >/dev/null
	out=$(o wallet import_pkcs12 -wallet imported -pwd "$P" -pkcs12file app.p12 -pkcs12pwd 'P12#Pass1')
	expect_match "$h: import_pkcs12 succeeds" 'successfully' "$out"
	out=$(o wallet display -wallet imported -pwd "$P")
	expect_match "$h: imported cert is a user cert" 'User Certificates:[[:space:]]*Subject:[[:space:]]*CN=app01' "$(tr '\n' ' ' <<<"$out")"

	section "$h: change_pwd"
	out=$(o wallet change_pwd -wallet pw_only -oldpwd "$P" -newpwd 'Test#Wallet2')
	expect_match "$h: change_pwd succeeds" 'password has been changed' "$out"
	out=$(o wallet display -wallet pw_only -pwd "$P")
	expect_match "$h: old password no longer opens the wallet" 'incorrect password|PKI-|Invalid' "$out"
	out=$(o wallet display -wallet pw_only -pwd 'Test#Wallet2')
	expect_match "$h: new password opens the wallet" 'Trusted Certificates' "$out"
done

summary
