#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal reproducer (a): variants (see min_k.F90) bug, fix, noret, nosum, plain, vol, maxt, max2, localf; build (CPU,
# with the PTX and a SASS check of kexp: max/select instructions, local stores, calls) and/or run (GPU).
# usage: bash run_min.sh build|run|all [variants]
export PATH=/opt/nvidia/hpc_sdk/Linux_x86_64/26.9/compilers/bin:$PATH
CU=/opt/nvidia/hpc_sdk/Linux_x86_64/26.9/cuda/13.3/bin
what=${1:-all}; shift; VARS=${*:-"bug fix noret nosum plain vol maxt max2 localf"}
LIB="-O3 -mp=gpu -gpu=cc120 -cpp -mp -fPIC -Munixlogical -Mnovect -Kieee"
MAIN="-O3 -Mnovect -Kieee -Mnoinline -mp=gpu -gpu=cc120 -Munixlogical"
cd "$(dirname "$0")" || exit 1
for v in $VARS; do
    D=build_min_$v
    case $v in
        bug) def="";; fix) def="-DFIX";; noret) def="-DNORET";; nosum) def="-DNOSUM";; maxt) def="-DNOSUM -DMAXT";;
        max2) def="-DNOSUM -DMAX2";; localf) def="-DNOSUM -DLOCALF";;
        plain) def="-DNOSUM -DPLAIN";; vol) def="-DNOSUM -DVOL";;
    esac
    if [[ $what != run ]]; then
        rm -rf $D; mkdir $D
        ( cd $D && nvfortran -c $LIB ../min_fp.f90 && nvfortran -c $LIB $def ../min_k.F90 && nvfortran -c $LIB ../min_dirty.f90 \
          && nvfortran -c $MAIN ../min_main.f90 \
          && nvfortran -mp=gpu -gpu=cc120 min_main.o min_k.o min_fp.o min_dirty.o -o m.out \
          && nvfortran -S -c $LIB -gpu=keepptx $def ../min_k.F90 -o /dev/null ) > $D/build.log 2>&1 \
            || { echo "$v: build FAILED"; tail -5 $D/build.log; continue; }
        $CU/cuobjdump -sass $D/m.out 2>/dev/null | awk '/Function :/ {p = index($0, "kexp") > 0} p' \
            | grep -oE '/\*[0-9a-f]{4}\*/ +[^;]*;' > $D/kexp.sass
        echo "$v ($def): kexp SASS $(grep -vc NOP $D/kexp.sass) instr, FMNMX $(grep -c FMNMX $D/kexp.sass)," \
             "FSEL $(grep -c FSEL $D/kexp.sass), LD.E $(grep -c 'LD\.E' $D/kexp.sass), STL $(grep -c STL $D/kexp.sass)," \
             "CALL $(grep -c CALL $D/kexp.sass); ptx files: $(ls $D/*.ptx 2>/dev/null | wc -l)"
    fi
    if [[ $what != build ]]; then
        echo "== $v ($def)"
        OMP_TARGET_OFFLOAD=MANDATORY timeout 120 $D/m.out
    fi
done
