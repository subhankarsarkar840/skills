#!/usr/bin/env bash
set -euo pipefail

# Exercise the generated sub-node GPU block in submit_records.sh: it is emitted
# only for a 1-7 GPU cell that does not pin CUDA_VISIBLE_DEVICES itself, the
# ungated pick chooses the most-free devices, the min_free_gpu_mib headroom
# gate starts when satisfied and fails closed at its deadline, and the
# validator accepts the optional field exactly where the generator honours it.
#
# Login-safe: nvidia-smi is mocked, nothing computes.

readonly TEST_DIRECTORY="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly PACKAGE_ROOT="$(cd "$TEST_DIRECTORY/.." && pwd)"

# shellcheck source=../scripts/lib/submit_records.sh
source "$PACKAGE_ROOT/scripts/lib/submit_records.sh"
# shellcheck source=../scripts/lib/submit_validation.sh
source "$PACKAGE_ROOT/scripts/lib/submit_validation.sh"

test_root="$(mktemp -d /tmp/research-workflow-gpu.XXXXXX)"
trap 'rm -rf "$test_root"' EXIT

passed_case_count=0

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

pass() {
  passed_case_count=$((passed_case_count + 1))
  printf 'ok: %s\n' "$1"
}

render_block() {
  resources_json=$1
  environment_json=$2
  build_generated_gpu_selection_block
}

# ------------------------------------------------------- emission decisions

[ -z "$(render_block '{"select":"1:ncpus=8:ngpus=8"}' '{}')" ] ||
  fail "block emitted for a full-node request"
pass "full-node request emits no block"

[ -z "$(render_block '{"select":"1:ncpus=4:ngpus=0"}' '{}')" ] ||
  fail "block emitted for a CPU-only request"
pass "CPU-only request emits no block"

[ -z "$(render_block '{"select":"1:ncpus=1:ngpus=1"}' '{"CUDA_VISIBLE_DEVICES":"3"}')" ] ||
  fail "block emitted although the manifest pins CUDA_VISIBLE_DEVICES"
pass "a manifest CUDA_VISIBLE_DEVICES suppresses the block"

rendered="$(render_block '{"select":"1:ncpus=1:ngpus=1"}' '{}')"
grep -q "sed -n '1,1p'" <<<"$rendered" || fail "1-GPU pick does not select one device"
pass "1-GPU request renders a single-device pick"

# ------------------------------------------------------- ungated execution

mock_bin=$test_root/bin
mkdir -p "$mock_bin"

write_mock_nvidia_smi() {
  printf '%s\n' '#!/bin/sh' "$@" > "$mock_bin/nvidia-smi"
  chmod +x "$mock_bin/nvidia-smi"
}

write_probe_script() {
  {
    printf '%s\n' '#!/bin/bash' 'set -euo pipefail'
    build_generated_gpu_selection_block
    printf '%s\n' 'echo "picked=${CUDA_VISIBLE_DEVICES:-unset}"'
  } > "$test_root/probe.sh"
  bash -n "$test_root/probe.sh" || fail "rendered block is not valid bash"
}

# The probes run with CUDA_VISIBLE_DEVICES cleared: inside a real PBS GPU
# allocation the variable can arrive pre-set (observed 2026-08-19 on amilan006
# as a GPU UUID), and the block then correctly skips itself — which is the
# behaviour under test in the suppression case above, not here.
resources_json='{"select":"1:ncpus=4:ngpus=2"}'
environment_json='{}'
write_probe_script
write_mock_nvidia_smi 'echo "0, 30000"' 'echo "1, 5000"' 'echo "2, 42000"' 'echo "3, 12000"'
result="$(CUDA_VISIBLE_DEVICES= PATH="$mock_bin:$PATH" bash "$test_root/probe.sh")"
[ "$result" = "picked=2,0" ] ||
  fail "ungated pick chose '$result' instead of the two most-free devices"
pass "ungated pick exports the most-free devices"

# ------------------------------------------------------------ headroom gate

resources_json='{"select":"1:ncpus=4:ngpus=2","min_free_gpu_mib":10000}'
environment_json='{}'
write_probe_script
grep -q 'GPU headroom gate' "$test_root/probe.sh" ||
  fail "min_free_gpu_mib did not render the headroom gate"
pass "min_free_gpu_mib renders the headroom gate"

write_mock_nvidia_smi 'echo "0, 30000"' 'echo "1, 5000"' 'echo "2, 42000"' 'echo "3, 12000"'
result="$(CUDA_VISIBLE_DEVICES= PATH="$mock_bin:$PATH" bash "$test_root/probe.sh")"
[ "$result" = "picked=2,0" ] || fail "gate with met headroom picked '$result'"
pass "met headroom starts immediately with the most-free devices"

write_mock_nvidia_smi 'echo "0, 3000"' 'echo "1, 5000"'
if CUDA_VISIBLE_DEVICES= PATH="$mock_bin:$PATH" WORKFLOW_GPU_WAIT_DEADLINE_SECONDS=0 \
    bash "$test_root/probe.sh" > "$test_root/unmet.out" 2>&1; then
  fail "gate passed although headroom was never available"
fi
grep -q "GPU headroom gate" "$test_root/unmet.out" ||
  fail "gate timeout did not name itself in the error"
pass "unmet headroom fails closed at the deadline"

# ---------------------------------------------------------------- validation

workflow_fail() {
  printf 'workflow_fail: %s\n' "$1" >&2
  exit 1
}
# The queue-policy check talks to qstat and is not under test here.
validate_resources_against_queue_policy() { :; }

resources_json='{"project":"neural-operator.spons","queue":"standard","select":"1:ncpus=1:ngpus=1","walltime":"01:00:00","min_free_gpu_mib":24000}'
( validate_resource_request ) || fail "a valid min_free_gpu_mib was rejected"
pass "min_free_gpu_mib accepted on a 1-GPU request"

resources_json='{"project":"neural-operator.spons","queue":"standard","select":"1:ncpus=4:ngpus=0","walltime":"01:00:00","min_free_gpu_mib":24000}'
if ( validate_resource_request ) 2>/dev/null; then
  fail "min_free_gpu_mib accepted on a CPU-only request, where it is ignored"
fi
pass "min_free_gpu_mib rejected where the generator would silently ignore it"

printf '\nall %s cases passed\n' "$passed_case_count"
