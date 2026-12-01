#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the reproducer (separate files, as the library) with nvfortran -O0/-O2/-O3 and ifx -O3 / -O3 -ipo, for each
# VARIANT. usage: run.sh <dir with the sources>
S=$1; W=$(mktemp -d); cd $W
N=/opt/nvidia/hpc_sdk/Linux_x86_64/26.9/compilers/bin/nvfortran
for v in 0 1 2; do
    for c in "nv -O0" "nv -O2" "nv -O3" "nv -O3 -Mnovect -Kieee" "ifx -O3" "ifx -O3 -ipo" "gf -O3"; do
        set -- $c; comp=$1; shift; fl="$*"
        case $comp in
            nv) cc="$N -Mpreprocess";; ifx) cc="ifx -fpp";; gf) cc="gfortran -cpp";;
        esac
        rm -f *.o *.mod x
        ( [[ $comp == ifx ]] && source /opt/intel/oneapi/setvars.sh > /dev/null 2>&1
          for f in r_types r_lin r_law r_main; do $cc $fl -DVARIANT=$v -c $S/$f.f90 -o $f.o || exit 1; done
          $cc $fl r_types.o r_lin.o r_law.o r_main.o -o x && printf 'VARIANT %s  %-24s ' $v "$c" && ./x ) 2>&1 | grep -v "^$"
    done
done
rm -rf $W
