#!/usr/bin/env bash
# Two sessions transfer in opposite directions at the same time. Proves no lost
# updates and checks that lock ordering produced no deadlock retries.
set -euo pipefail
cd "$(dirname "$0")/.."
DB=PayCoreLedger
RUN="cc$(date +%s)"
q() { scripts/sql.sh -d "$DB" -h -1 -W -Q "SET NOCOUNT ON; $1" | tr -d '\r'; }

read -r A B <<<"$(scripts/sql.sh -d "$DB" -h -1 -W -v RunId="$RUN" -i /work/tests/concurrency_setup.sql | tr -d '\r' | tail -n 1)"

scripts/sql.sh -d "$DB" -v RunId="$RUN" Dir=ab Src="$A" Dst="$B" -i /work/tests/concurrency_worker.sql & P1=$!
scripts/sql.sh -d "$DB" -v RunId="$RUN" Dir=ba Src="$B" Dst="$A" -i /work/tests/concurrency_worker.sql & P2=$!
wait "$P1"
wait "$P2"

RESULT=$(q "SELECT CONCAT(
  (SELECT COUNT(*) FROM ledger.JournalEntries WHERE IdempotencyKey LIKE '$RUN-%' AND TxnType='TRANSFER'), ':',
  (SELECT COUNT(*) FROM wallet.Wallets WHERE WalletId IN ($A,$B) AND Balance=5000), ':',
  (SELECT COUNT(*) FROM reporting.vw_WalletReconciliation WHERE Drift<>0), ':',
  (SELECT COUNT(*) FROM audit.ApiRequestLog WHERE IdempotencyKey LIKE '$RUN-%' AND LastRetryError=1205))")
echo "transfers:balanced_wallets:drift:deadlock_retries = $RESULT"
[[ "$RESULT" == "400:2:0:0" ]] || { echo "CONCURRENCY TEST FAILED"; exit 1; }
echo "CONCURRENCY TEST PASSED"
