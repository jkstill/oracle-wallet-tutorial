#!/bin/bash
# t01-tool-inventory.sh: record which wallet tools and commands each Oracle Home has.
#
# Verifies tutorial claims:
#   - 19c orapki has no "secretstore" command; 23ai orapki does.
#   - mkstore still exists in 23ai.
#   - orapki wallet create options (-auto_login, -auto_login_local, -auto_login_only).
#   - orapki wallet display gained a -details option in 23ai.
# Needs no database.

source "$(dirname "$0")/lib.sh"
new_work t01

for h in 19c 23ai; do
	use_home "$h"
	section "$h: $ORACLE_HOME"

	out=$(mkstore 2>&1 | head -3)
	echo "$out" | sed -n '1,2p'
	expect_match "$h: mkstore is present and runs" 'Oracle Secret Store Tool' "$out"

	top=$(orapki help -nologo 2>&1)
	echo "orapki top-level: $(grep -E '^orapki \[' <<<"$top")"

	create=$(orapki wallet help -nologo 2>&1 | grep -E '^create ')
	echo "orapki wallet $create"
	expect_match "$h: wallet create has -auto_login_local" 'auto_login_local' "$create"
	expect_match "$h: wallet create has -auto_login_only" 'auto_login_only' "$create"

	display=$(orapki wallet help -nologo 2>&1 | grep -E '^display ')
	echo "orapki wallet $display"

	ss=$(orapki secretstore help -nologo 2>&1)
	if [[ $h == 19c ]]; then
		expect_match "19c: orapki has no secretstore command" 'Invalid command: secretstore' "$ss"
	else
		expect_match "23ai: orapki secretstore create_credential exists" '^create_credential ' "$ss"
		expect_match "23ai: orapki secretstore list_credentials exists" '^list_credentials ' "$ss"
		expect_match "23ai: orapki wallet display has -details" '-details' "$display"
		echo "$ss" >"$WORK/orapki-secretstore-help-23ai.txt"
		echo "(full secretstore help saved to $WORK/orapki-secretstore-help-23ai.txt)"
	fi
done

summary
