#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
mkdir -p build
line=$(grep -n PROBE prefix.c | cut -d: -f1)
cat > build/trace.gdb <<EOF
set pagination off
break prefix.c:$line
commands
silent
printf "visit %d offset=%ld value=%d before=%d\n", i, (long)((char *)&a[i] - (char *)a), a[i], result
continue
end
run
EOF
for version in bad fixed; do
    flag=
    if [[ $version == fixed ]]; then flag=-DFIXED; fi
    gcc -std=c17 -Wall -Wextra -Werror -O0 -g $flag prefix.c -o build/$version
    for tag in zero nonzero; do
        out=build/$version-$tag
        gdb -q -nx -batch -ex "set args $tag" -x build/trace.gdb build/$version > "$out.log" 2>&1
        grep -q 'exited normally' "$out.log"
        grep -E '^(visit |sum=)' "$out.log" > "$out.trace"
        cat > "$out.want" <<'EXPECTED'
visit 0 offset=0 value=10 before=0
visit 1 offset=4 value=20 before=10
visit 2 offset=8 value=30 before=30
visit 3 offset=12 value=40 before=60
EXPECTED
        total=100
        if [[ $version == bad ]]; then
            extra=0
            if [[ $tag == nonzero ]]; then extra=77; total=177; fi
            echo "visit 4 offset=16 value=$extra before=100" >> "$out.want"
        fi
        echo "sum=$total" >> "$out.want"
        diff -u "$out.want" "$out.trace" || { echo TRACE_MISMATCH; exit 1; }
        echo "PASS $version $tag"
    done
done
# Stop at return before the caller can reuse the addresses.
end=$(grep -n 'return result;' prefix.c | cut -d: -f1)
cat > build/watch.gdb <<EOF
set pagination off
break sum
run zero
rwatch -location a[4]
commands
silent
printf "read i=%d before=%d pc=%p\\n",i,result,\$pc
x/i \$pc
continue
end
break prefix.c:$end
continue
printf "returned=%d\\n",result
disassemble /r sum
EOF
for version in bad fixed; do
    out=build/$version.watch
    gdb -q -nx -batch -x build/watch.gdb build/$version >"$out" 2>&1
    grep -q 'Hardware read watchpoint' "$out"
    grep -qx 'returned=100' "$out"
    reads=$(grep -c '^read i=' "$out" || :)
    if [[ $version == bad ]]; then
        [[ $reads == 1 ]] && grep -q '^read i=4 before=100 pc=' "$out" || exit 1
    else
        [[ $reads == 0 ]] || exit 1
    fi
    echo "PASS $version read-watch $reads"
done
echo 'SUMMARY: 6 PASS, 0 FAIL, 0 SKIP'
