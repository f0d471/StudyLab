#!/usr/bin/env bash
set -euo pipefail
[[ ${STUDYLAB_PROJECT:-} == ysyx-ref ]]
cd "$(dirname "$0")/.."

for top in E4Encoder E4Alu E4Shift E4Keyboard E4Vga E4Cpu; do
    SDL_VIDEODRIVER=dummy timeout 20s "./obj_dir/e4/$top/run" --check
done
./obj_dir/e4/semu e4/rom/sum.hex
SDL_VIDEODRIVER=dummy timeout 20s ./obj_dir/e4/E4Cpu/run --check --gpr-only --fault=pc

scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
expect_failure() {
    local pattern="$1"
    shift
    local status=0
    "$@" > "$scratch/failure" 2>&1 || status=$?
    if [[ $status != 1 ]] || ! grep -E "$pattern" "$scratch/failure"; then
        cat "$scratch/failure" >&2
        echo "Expected exit 1 and diagnostic $pattern, received $status" >&2
        return 1
    fi
}
expect_failure 'GPR r[0-3]:' env SDL_VIDEODRIVER=dummy timeout 20s ./obj_dir/e4/E4Cpu/run --check --fault=rd
expect_failure 'PC: RTL=.* REF=' env SDL_VIDEODRIVER=dummy timeout 20s ./obj_dir/e4/E4Cpu/run --check --fault=pc

vga="$PWD/obj_dir/e4/E4Vga/run"
mkdir -p "$scratch/obj_dir/e4"
cp obj_dir/e4/image.ppm "$scratch/obj_dir/e4/"
sed '1s/.*/000/' obj_dir/e4/image.hex > "$scratch/obj_dir/e4/image.hex"
(
    cd "$scratch"
    expect_failure 'VGA image mismatch at \(0,0\)' env SDL_VIDEODRIVER=dummy timeout 20s "$vga" --check
)
echo 'E4 T5–T9 checks passed, including three expected failures'
