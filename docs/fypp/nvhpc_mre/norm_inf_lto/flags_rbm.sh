#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Minimal reproducer (b): bug variant with other flag sets (LIBF / MAINF of run_rbm.sh). usage: bash flags_rbm.sh
cd "$(dirname "$0")" || exit 1
for fs in "plainO3|-O3 -mp=gpu -cpp|-O3 -mp=gpu -cpp" "O2|-O2 -mp=gpu -cpp|-O2 -mp=gpu -cpp" \
          "O1|-O1 -mp=gpu -cpp|-O1 -mp=gpu -cpp" \
          "inline|-O3 -mp=gpu -cpp -Munixlogical -Mnovect -Kieee|-O3 -mp=gpu -cpp -Munixlogical -Mnovect -Kieee"; do
    IFS='|' read -r tag lf mf <<< "$fs"
    echo "##### $tag: LIBF='$lf' MAINF='$mf'"
    LIBF="$lf" MAINF="$mf" bash run_rbm.sh build bug fix > /dev/null && LIBF="$lf" MAINF="$mf" bash run_rbm.sh run bug fix
done
