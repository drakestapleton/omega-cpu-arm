#!/bin/sh
# SPDX-License-Identifier: Apache-2.0
# gate.sh: Fail-closed verification gate for drakestapleton/omega-cpu-arm.
# Auto-detects x86_64 vs aarch64 host architecture; never misreports emulation as native silicon.
# Usage: sh gate.sh [PATH_TO_OMC]
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$SCRIPT_DIR"

LOCK_FILE="$SCRIPT_DIR/OMEGA_CORE.lock"
[ -f "$LOCK_FILE" ] || { echo "FAIL: missing OMEGA_CORE.lock" >&2; exit 2; }

PIN_SHA256=$(awk -F= '$1=="OMC_SHA256"{print $2}' "$LOCK_FILE")
PIN_COMMIT=$(awk -F= '$1=="OMEGA_MV_COMMIT"{print $2}' "$LOCK_FILE")
if [ -z "$PIN_SHA256" ] || [ "${#PIN_SHA256}" -ne 64 ]; then
    echo "FAIL: invalid OMC_SHA256 in OMEGA_CORE.lock" >&2
    exit 2
fi

OMC=${1:-${OMC:-"$SCRIPT_DIR/../omega-mv/seed/out/omc"}}
if [ ! -x "$OMC" ]; then
    echo "NOT_RUN: seeded compiler not found or not executable at $OMC" >&2
    echo "Hint: place omega-mv checkout at ../omega-mv or pass PATH_TO_OMC as argument." >&2
    exit 3
fi

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    else
        shasum -a 256 "$1" | awk '{print $1}'
    fi
}

# Step 1: Verify pinned omc SHA-256 against OMEGA_CORE.lock (fail-closed, exit 69)
GOT_SHA256=$(sha256_file "$OMC")
if [ "$GOT_SHA256" != "$PIN_SHA256" ]; then
    echo "REFUSED: omc sha256 mismatch (exit 69)" >&2
    echo "  expected: $PIN_SHA256 (omega-mv $PIN_COMMIT)" >&2
    echo "  got:      $GOT_SHA256 ($OMC)" >&2
    exit 69
fi
echo "PASS [1/5] omc_pin sha256=$GOT_SHA256 (omega-mv $PIN_COMMIT)"

# Auto-detect host architecture and execution runners
HOST_ARCH=$(uname -m)
A64_RUN=""
X86_RUN=""
A64_VERDICT="NOT_RUN"
X86_VERDICT="NOT_RUN"
MACOS_VERDICT="NOT_RUN"

case "$HOST_ARCH" in
    aarch64|arm64)
        A64_RUN=""
        A64_VERDICT="HOST_VERIFIED"
        if command -v qemu-x86_64-static >/dev/null 2>&1; then
            X86_RUN="qemu-x86_64-static"
            X86_VERDICT="EMULATED"
        elif command -v qemu-x86_64 >/dev/null 2>&1; then
            X86_RUN="qemu-x86_64"
            X86_VERDICT="EMULATED"
        else
            X86_RUN="NONE"
            X86_VERDICT="NOT_RUN"
        fi
        ;;
    x86_64|amd64)
        if command -v qemu-aarch64-static >/dev/null 2>&1; then
            A64_RUN="qemu-aarch64-static"
        elif command -v qemu-aarch64 >/dev/null 2>&1; then
            A64_RUN="qemu-aarch64"
        else
            echo "FAIL: x86_64 host requires qemu-aarch64-static or qemu-aarch64 to run AArch64 omc" >&2
            exit 3
        fi
        A64_VERDICT="EMULATED"
        X86_RUN=""
        X86_VERDICT="HOST_VERIFIED"
        ;;
    *)
        echo "FAIL: unsupported host architecture: $HOST_ARCH" >&2
        exit 2
        ;;
esac

run_a64() {
    if [ -n "$A64_RUN" ]; then
        "$A64_RUN" "$@"
    else
        "$@"
    fi
}

run_x86() {
    if [ -n "$X86_RUN" ]; then
        "$X86_RUN" "$@"
    else
        "$@"
    fi
}

compile_twice() {
    src=$1
    out1=$2
    out2=$3
    err1=$4
    err2=$5
    run_a64 "$OMC" < "$src" > "$out1" 2> "$err1"
    if [ -s "$err1" ]; then
        echo "FAIL: non-empty stderr on build 1 of $src: $(cat "$err1")" >&2
        exit 1
    fi
    run_a64 "$OMC" < "$src" > "$out2" 2> "$err2"
    if [ -s "$err2" ]; then
        echo "FAIL: non-empty stderr on build 2 of $src: $(cat "$err2")" >&2
        exit 1
    fi
    if ! cmp -s "$out1" "$out2"; then
        echo "FAIL: non-deterministic compilation for $src (build1 != build2)" >&2
        exit 1
    fi
    chmod 755 "$out1"
}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/omega-cpu-arm-gate.XXXXXXXX")
trap 'rm -rf "$TMP"' EXIT

# Step 2: om/arm_engine.om — 2x deterministic AArch64 + 2x deterministic target x86linux, run both, compare outputs
compile_twice "$SCRIPT_DIR/om/arm_engine.om" "$TMP/arm_a64.1" "$TMP/arm_a64.2" "$TMP/arm_a64.1.err" "$TMP/arm_a64.2.err"
A64_SHA=$(sha256_file "$TMP/arm_a64.1")
A64_BYTES=$(wc -c < "$TMP/arm_a64.1" | awk '{print $1}')

{ printf 'target x86linux\n'; cat "$SCRIPT_DIR/om/arm_engine.om"; } > "$TMP/arm_engine_x86.om"
compile_twice "$TMP/arm_engine_x86.om" "$TMP/arm_x86.1" "$TMP/arm_x86.2" "$TMP/arm_x86.1.err" "$TMP/arm_x86.2.err"
X86_SHA=$(sha256_file "$TMP/arm_x86.1")
X86_BYTES=$(wc -c < "$TMP/arm_x86.1" | awk '{print $1}')

run_a64 "$TMP/arm_a64.1" > "$TMP/arm_a64.out"
grep -q "OMEGA-ARM-ENGINE PASS" "$TMP/arm_a64.out" || {
    echo "FAIL: AArch64 arm_engine missing PASS summary" >&2
    cat "$TMP/arm_a64.out" >&2
    exit 1
}
grep -q "negative_contract_refusals (12/12 fail-closed)" "$TMP/arm_a64.out" || {
    echo "FAIL: AArch64 arm_engine missing 12/12 negative contract refusals" >&2
    cat "$TMP/arm_a64.out" >&2
    exit 1
}

if [ "$X86_RUN" != "NONE" ]; then
    run_x86 "$TMP/arm_x86.1" > "$TMP/arm_x86.out"
    if ! cmp -s "$TMP/arm_a64.out" "$TMP/arm_x86.out"; then
        echo "FAIL: AArch64 and x86linux arm_engine outputs differ!" >&2
        diff -u "$TMP/arm_a64.out" "$TMP/arm_x86.out" >&2 || true
        exit 1
    fi
    CROSS_NOTE="outputs=BIT_IDENTICAL"
else
    CROSS_NOTE="x86_run=NOT_RUN(no_qemu_x86_64)"
fi

echo "PASS [2/5] arm_engine a64=${A64_BYTES}B(sha256=${A64_SHA}) x86=${X86_BYTES}B(sha256=${X86_SHA}) $CROSS_NOTE"
sed 's/^/  | /' "$TMP/arm_a64.out"

# Step 3: om/adapters/test.om & main.om (composed after om/directives/om2.om + om/adapters/lib.om)
cat "$SCRIPT_DIR/om/directives/om2.om" "$SCRIPT_DIR/om/adapters/lib.om" "$SCRIPT_DIR/om/adapters/test.om" > "$TMP/adapters_test.om"
compile_twice "$TMP/adapters_test.om" "$TMP/adapters_test.1" "$TMP/adapters_test.2" "$TMP/adapters_test.1.err" "$TMP/adapters_test.2.err"
run_a64 "$TMP/adapters_test.1" > "$TMP/adapters_test.out"
grep -q "ALL PASS spark-adapters" "$TMP/adapters_test.out" || {
    echo "FAIL: adapters/test.om missing ALL PASS spark-adapters" >&2
    cat "$TMP/adapters_test.out" >&2
    exit 1
}

cat "$SCRIPT_DIR/om/directives/om2.om" "$SCRIPT_DIR/om/adapters/lib.om" "$SCRIPT_DIR/om/adapters/main.om" > "$TMP/adapters_main.om"
compile_twice "$TMP/adapters_main.om" "$TMP/adapters_main.1" "$TMP/adapters_main.2" "$TMP/adapters_main.1.err" "$TMP/adapters_main.2.err"
run_a64 "$TMP/adapters_main.1" > "$TMP/adapters_main.out"

AD_SHA=$(sha256_file "$TMP/adapters_test.1")
AD_BYTES=$(wc -c < "$TMP/adapters_test.1" | awk '{print $1}')
echo "PASS [3/5] adapters_test=${AD_BYTES}B(sha256=${AD_SHA}) + adapters_main verified"

# Step 4: om/target/spark_20core.om (standalone + composed with target_desc.om, regalloc.om, isel.om)
compile_twice "$SCRIPT_DIR/om/target/spark_20core.om" "$TMP/spark20.1" "$TMP/spark20.2" "$TMP/spark20.1.err" "$TMP/spark20.2.err"
SP_SHA=$(sha256_file "$TMP/spark20.1")
SP_BYTES=$(wc -c < "$TMP/spark20.1" | awk '{print $1}')

{
    cat "$SCRIPT_DIR/om/directives/om2.om"
    cat "$SCRIPT_DIR/om/target/target_desc.om"
    cat "$SCRIPT_DIR/om/target/regalloc.om"
    cat "$SCRIPT_DIR/om/target/isel.om"
    tail -n +2 "$SCRIPT_DIR/om/target/spark_20core.om"
} > "$TMP/spark20_composed.om"
compile_twice "$TMP/spark20_composed.om" "$TMP/spark20_c.1" "$TMP/spark20_c.2" "$TMP/spark20_c.1.err" "$TMP/spark20_c.2.err"
SPC_SHA=$(sha256_file "$TMP/spark20_c.1")
SPC_BYTES=$(wc -c < "$TMP/spark20_c.1" | awk '{print $1}')
echo "PASS [4/5] spark_20core standalone=${SP_BYTES}B(sha256=${SP_SHA}) composed_with_target_desc=${SPC_BYTES}B(sha256=${SPC_SHA})"

# Step 5: Fail-closed compiler negative control (untyped add must be refused)
set +e
printf 'om2\nfn main to int\nret add 1 2\nend\n' | run_a64 "$OMC" > "$TMP/bad.bin" 2> "$TMP/bad.err"
BAD_RC=$?
set -e
if [ "$BAD_RC" -eq 0 ]; then
    echo "FAIL [5/5] negative compiler control escaped (compiled invalid untyped add)" >&2
    exit 1
fi
echo "PASS [5/5] neg_compiler_control refused_rc=$BAD_RC"

echo "VERDICTS: host_arch=$HOST_ARCH aarch64=$A64_VERDICT x86linux=$X86_VERDICT macos=$MACOS_VERDICT"
echo "OMEGA-CPU-ARM GATE PASS"
