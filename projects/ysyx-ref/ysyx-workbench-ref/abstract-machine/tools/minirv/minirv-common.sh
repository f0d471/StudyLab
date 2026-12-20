#!/bin/bash
set -e

src=${*: -1}
dst=${*: -2:1}
cc=$1
flags=${*: 2:$#-4}

dst_S=${dst%.o}.S
CROSS="${CROSS_COMPILE:-riscv64-unknown-elf-}"
if [[ "$src" == *.S ]] ; then
  cp "$src" "$dst_S"
else
  "${CROSS}$cc" $flags -S -o "$dst_S" "$src"
fi

# replace pseudo instructions for load/store
sp="[[:space:]]*"
sp_require="[[:space:]]+"
reg="[[:alnum:]]+"
comma="$sp,$sp"
symbol="[[:alnum:]\._]+"
sed -E -i -e "s/(l[bhw]u?)${sp_require}(${reg})${comma}(${symbol})(${sp}[-+]${sp}${symbol})?${sp}\$/la \2, \3\4; \1 \2, 0(\2);/" \
          -e "s/(s[bhw])${sp_require}(${reg})${comma}(${symbol})(${sp}[-+]${sp}${symbol})?${comma}(${reg})${sp}\$/la \5, \3\4; \1 \2, 0(\5);/" $dst_S

# The halfword macros split a memory operand into two byte addresses.
# GAS cannot add 1 to %lo(symbol)(base). Resolve the relocation once in
# gp (reserved by minirv). Sign-extend only after both bytes are read.
sed -E -i \
  -e 's/^[[:space:]]*(sh|lhu)[[:space:]]+([[:alnum:]]+),[[:space:]]*(%lo\([^)]+\))\(([[:alnum:]]+)\)/\taddi gp,\4,\3; \1 \2,0(gp)/' \
  -e 's/^[[:space:]]*lh[[:space:]]+([[:alnum:]]+),[[:space:]]*(%lo\([^)]+\))\(([[:alnum:]]+)\)/\taddi gp,\3,\2; lhu \1,0(gp); slli \1,\1,16; srai \1,\1,16/' "$dst_S"

# insert inst-replace.h to each .h files
minirv_path=$AM_HOME/tools/minirv
lut_bin_path=$minirv_path/lut.bin
sed -i "1i#include \"$minirv_path/inst-replace.h\"" $dst_S
flock $minirv_path/.lock -c "test -e $lut_bin_path || (cd $minirv_path && gcc gen-lut.c && ./a.out && rm a.out)"

src_dir=`dirname "$src"`
"${CROSS}gcc" -I"$src_dir" $flags -D_LUT_BIN_PATH=\"$lut_bin_path\" -Wno-trigraphs -c -o "$dst" "$dst_S"

# set a non-standard extension flag in e_flags to indicate minirv
/bin/echo -ne '\x80' | dd of=$dst bs=1 seek=39 count=1 conv=notrunc 2> /dev/null
