#!/usr/bin/env bash
set -euo pipefail

ULTRON_BIN="${1:-/usr/local/bin/ultron}"
DIR="$(cd "$(dirname "$0")" && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0

expect_compile_fail() {
    local file="$1"
    local log="$TMP/${file}.log"
    if "$ULTRON_BIN" compilar "$DIR/$file" -o "$TMP/bin_neg" < /dev/null > "$log" 2>&1; then
        echo "❌ FAIL (deveria falhar na compilacao): $file"
        FAIL=$((FAIL + 1))
    else
        echo "✅ PASS (rejeitado AOT): $file"
        PASS=$((PASS + 1))
    fi
}

expect_run_output() {
    local file="$1"
    local expected="$2"
    shift 2
    local bin="$TMP/${file}.bin"
    local log="$TMP/${file}.log"
    if ! "$ULTRON_BIN" compilar "$DIR/$file" "$@" -o "$bin" < /dev/null > "$log" 2>&1; then
        echo "❌ FAIL (falha de compilacao): $file $*"
        cat "$log"
        FAIL=$((FAIL + 1))
        return
    fi
    local actual
    actual="$("$bin" < /dev/null 2>&1)"
    if [ "$actual" = "$expected" ]; then
        echo "✅ PASS (compilado e validado): $file $*"
        PASS=$((PASS + 1))
    else
        echo "❌ FAIL (saida divergente em $file $*):"
        echo "   Esperado: $expected"
        echo "   Recebido: $actual"
        FAIL=$((FAIL + 1))
    fi
}

expect_native_matches_c() {
    local file="$1"
    local bin_nat="$TMP/${file}.nat"
    local bin_c="$TMP/${file}.c"
    "$ULTRON_BIN" compilar "$DIR/$file" -o "$bin_nat" < /dev/null > /dev/null 2>&1
    "$ULTRON_BIN" compilar "$DIR/$file" --lto -o "$bin_c" < /dev/null > /dev/null 2>&1
    local out_nat out_c sz_nat
    out_nat="$("$bin_nat" < /dev/null 2>&1)"
    out_c="$("$bin_c" < /dev/null 2>&1)"
    sz_nat="$(stat -c%s "$bin_nat")"
    if [ "$out_nat" = "$out_c" ] && [ "$sz_nat" -lt 3072 ]; then
        echo "✅ PASS (paridade Nativo x86_64 [${sz_nat}B] == Backend C): $file"
        PASS=$((PASS + 1))
    else
        echo "❌ FAIL (paridade Nativo vs C em $file, sz=${sz_nat}B):"
        echo "   Nativo: $out_nat"
        echo "   C:      $out_c"
        FAIL=$((FAIL + 1))
    fi
}

expect_compile_fail neg_alias_uaf.ult
expect_compile_fail neg_alias_rev_uaf.ult
expect_compile_fail neg_concurrent_kill.ult
expect_compile_fail neg_concurrent_kill_avancado.ult
expect_compile_fail neg_loop_kill_outer.ult

expect_run_output pos_concurrent_safe.ult "CONCURRENT_SAFE_OK"
expect_run_output pos_branch_and_rebind.ult $'77\n77'
expect_run_output pos_defer_throw.ult "erro_3"
expect_run_output pos_fstr_and_json.ult $'item[42]_ok\n{"a":1}'
expect_run_output pos_fstr_and_json.ult $'item[42]_ok\n{"a":1}' --lto
expect_run_output pos_fstr_and_json.ult $'item[42]_ok\n{"a":1}' --fast-math
expect_run_output pos_interproc_stack_ptr.ult "14"
expect_run_output pos_kill_param_not_stack.ult "KILL_PARAM_SAFE_OK"
expect_run_output pos_range_full.ult "RANGE_FULL_OK"
expect_run_output pos_slice_and_tuples.ult "SLICE_AND_TUPLES_OK"
expect_native_matches_c pos_native_edges.ult
expect_native_matches_c pos_native_mutual_rec.ult
expect_native_matches_c pos_native_strings_io.ult
expect_native_matches_c pos_native_lists_objs.ult
expect_native_matches_c pos_native_concurrency.ult
expect_native_matches_c pos_native_json_dicts.ult

echo "=========================================="
echo "Safety Suite: PASS=$PASS FAIL=$FAIL"
echo "=========================================="
[ "$FAIL" -eq 0 ]
