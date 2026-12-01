#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal reproducer (b): rbm_inv.F90 (library flags) and rbm_main.F90 (test flags), linked as objects. Variants
# "name:gpu-arch:cpp-defines" (defines separated by commas). build (CPU) and/or run (GPU).
# usage: bash run_rbm.sh build|run|all [variant names]; LIBF / MAINF replace the flags (without -gpu) of the two files
export PATH=/opt/nvidia/hpc_sdk/Linux_x86_64/26.9/compilers/bin:$PATH
what=${1:-all}; shift
ALL="bug:cc120,lto: fix:cc120,lto:-DFIX nolto:cc120: nosum:cc120,lto:-DNOSUM nomax:cc120,lto:-DNOMAX
     explicit:cc120,lto:-DEXPLICIT nogetri:cc120,lto:-DNOGETRI nolu:cc120,lto:-DNOLU"
SEL=${*:-""}
cd "$(dirname "$0")" || exit 1
for spec in $ALL; do
    IFS=: read -r name A def <<< "$spec"
    def=${def//,/ }
    [[ -n $SEL && " $SEL " != *" $name "* ]] && continue
    LIB="${LIBF:--O3 -mp=gpu -cpp -mp -fPIC -Munixlogical -Mnovect -Kieee} -gpu=$A"
    MAIN="${MAINF:--Mnoinline -mp=gpu -mp -O3 -Munixlogical -Mnovect -Kieee -cpp} -gpu=$A"
    D=build_rbm_$name
    if [[ $what != run ]]; then
        rm -rf $D; mkdir $D
        (
            cd $D || exit 1
            nvfortran -c $LIB $def ../rbm_inv.F90 && nvfortran -c $MAIN $def ../rbm_main.F90 \
                && nvfortran -mp=gpu -gpu=$A rbm_main.o rbm_inv.o -o rbm.out
        ) > $D/build.log 2>&1 || { echo "$name: build FAILED"; tail -5 $D/build.log; continue; }
    fi
    if [[ $what != build ]]; then
        echo "== $name (-gpu=$A $def)"
        [[ -x $D/rbm.out ]] && OMP_TARGET_OFFLOAD=MANDATORY timeout 120 $D/rbm.out
    fi
done
