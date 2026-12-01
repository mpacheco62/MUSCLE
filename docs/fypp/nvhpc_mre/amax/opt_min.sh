#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal reproducer (a), PTX only (CPU): for each optimization level and flag set, is amax computed and stored before the
# call? Counts in the PTX of kexp: max / selp / setp (maxval), st.local (the store of amax), 32-bit loads (of t).
export PATH=/opt/nvidia/hpc_sdk/Linux_x86_64/26.9/compilers/bin:$PATH
cd "$(dirname "$0")" || exit 1
D=build_opt; rm -rf $D; mkdir $D; cd $D || exit 1
nvfortran -c -O3 -mp=gpu -gpu=cc120 ../min_fp.f90 > /dev/null 2>&1
for fl in "-O0" "-O1" "-O2" "-O3" "-O3 -Kieee -Mnovect" "-O3 -Kieee -Mnovect -cpp -mp -fPIC -Munixlogical" "-fast"; do
    for def in "-DNOSUM" "" "-DFIX" "-DNOSUM -DMAX2" "-DNOSUM -DVOL"; do
        rm -f *.ptx
        nvfortran -S -c -mp=gpu -gpu=cc120,keepptx -cpp $fl $def ../min_k.F90 -o /dev/null > log 2>&1 \
            || { echo "$fl $def FAILED"; continue; }
        awk '/\.func min_k_kexp_/ {p = 1} p && /^}/ {p = 0} p' *.ptx > k.ptx
        printf '%-50s %-16s max/selp/setp %2d  st.local %2d  ld.b32/f32 %2d  ptx lines %3d\n' "$fl" "${def:-default}" \
            "$(grep -cE 'max\.|selp|setp' k.ptx)" "$(grep -c 'st\.local' k.ptx)" \
            "$(grep -cE 'ld\.(global\.)?(b32|f32)' k.ptx)" "$(wc -l < k.ptx)"
    done
done
