#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Reproducer (a), extra forms (min_k2.F90), PTX only (CPU): per routine, counts of max/min/selp/setp, add.f32 (sum),
# st.local and 32-bit loads; OpenMP (-mp=gpu) and OpenACC (-acc -DACC) builds.
export PATH=/opt/nvidia/hpc_sdk/Linux_x86_64/26.9/compilers/bin:$PATH
cd "$(dirname "$0")" || exit 1
D=build_opt2; rm -rf $D; mkdir $D; cd $D || exit 1
for mode in omp acc; do
    F="-O3 -mp=gpu -gpu=cc120,keepptx -Kieee -Mnovect"
    [[ $mode == acc ]] && F="-O3 -acc -gpu=cc120,keepptx -Kieee -Mnovect -DACC"
    rm -f *.ptx *.mod *.o
    fp=../min_fp.f90; [[ $mode == acc ]] && fp=../min_fp_acc.f90
    nvfortran -c ${F/,keepptx/} $fp > log 2>&1 || { echo "$mode min_fp FAILED"; cat log | head -5; continue; }
    nvfortran -S -c -cpp $F ../min_k2.F90 -o /dev/null > log 2>&1 || { echo "$mode min_k2 FAILED"; head -5 log; continue; }
    for f in k_ret k_expr k_both k_minval k_sum k_loop k_acc; do
        awk -v fn="min_k2_${f}_(" 'index($0, ".func") && index($0, fn) {p = 1} p && /^}/ {p = 0} p' *.ptx > k.ptx
        printf '%-4s %-9s max/min/selp/setp %2d  add.f32 %2d  st.local %2d  ld.b32 %2d  lines %3d\n' $mode $f \
            "$(grep -cE 'max\.|min\.|selp|setp' k.ptx)" "$(grep -c 'add\.f32' k.ptx)" "$(grep -c 'st\.local' k.ptx)" \
            "$(grep -cE 'ld\.(global\.)?(b32|f32)' k.ptx)" "$(wc -l < k.ptx)"
    done
done
