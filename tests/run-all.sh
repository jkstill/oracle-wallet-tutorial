#!/bin/bash
# run-all.sh: run every test and save each test's output under work/logs.
#
# Usage:
#   ./run-all.sh              prompts once for the database password
#   DB_PASSWORD=... ./run-all.sh
#
# See Test-Procedure.md for what each test checks and what is not covered.

source "$(dirname "$0")/lib.sh"
need_db_password
export DB_PASSWORD

LOGS=$WORK_ROOT/logs
mkdir -p "$LOGS"
failed=()

for t in "$TESTS_DIR"/t[0-9][0-9]-*.sh; do
	name=$(basename "$t" .sh)
	printf '%-36s ' "$name"
	if "$t" >"$LOGS/$name.log" 2>&1; then
		echo "ok   ($(tail -1 "$LOGS/$name.log" | sed -E 's/^---- [^:]+: //'))"
	else
		echo "FAIL ($(tail -1 "$LOGS/$name.log" | sed -E 's/^---- [^:]+: //'))"
		failed+=("$name")
	fi
done

echo
echo "Logs: $LOGS"
if ((${#failed[@]})); then
	echo "Failed: ${failed[*]}"
	exit 1
fi
echo "All tests passed."
