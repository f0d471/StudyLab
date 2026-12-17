#!/usr/bin/env bash
# Build cpu-tests RV32 images in ysyx-ref sandbox.
# Build only. Do not treat a successful link as an ISA test.
set -euo pipefail

cd "$(dirname "$0")/../am-kernels/tests/cpu-tests"
[[ ${STUDYLAB_PROJECT:-} == ysyx-ref && -f ${AM_HOME:-}/Makefile ]] || {
  echo "Use the ysyx-ref sandbox with AM_HOME set (got STUDYLAB_PROJECT=${STUDYLAB_PROJECT:-unset})." >&2
  exit 2
}

export LC_ALL=C
export CFLAGS=-ffreestanding
prefix=riscv64-unknown-elf-
"${prefix}gcc" --version | head -1

if (( $# == 0 )); then
  set -- dummy add wrong
fi
if [[ $1 == --all ]]; then
  mapfile -t tests < <(LC_ALL=C ls tests/*.c | sort)
  set -- "${tests[@]}"
fi

mk=$(mktemp)
trap 'rm -f "$mk"' EXIT

count=0
for test in "$@"; do
  name=${test#tests/}
  name=${name%.c}
  [[ $name =~ ^[a-zA-Z0-9_-]+$ && -f tests/$name.c ]] || {
    echo "Unknown cpu-test: $test" >&2
    exit 2
  }
  printf 'NAME = %s\nSRCS = tests/%s.c\ninclude $(AM_HOME)/Makefile\n' "$name" "$name" > "$mk"
  make -s -f "$mk" ARCH=riscv32-nemu CROSS_COMPILE="$prefix" image
  image=build/$name-riscv32-nemu
  for ext in elf bin txt; do
    test -s "$image.$ext"
  done
  count=$((count + 1))
  echo "BUILT $image.bin"
done
echo "TOTAL_BUILT=$count"
