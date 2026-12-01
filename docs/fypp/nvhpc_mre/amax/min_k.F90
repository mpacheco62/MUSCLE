! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (a), part 2: amax = maxval(abs(x)) is only passed by reference to fexp (module min_fp, compiled
! apart). Expected e = binary exponent of the largest |t(i)|. Variants (cpp):
!   default  local amax = maxval(abs(x)), e = fexp(amax), with s = sum(abs(x)) and an early return when s == 0
!   -DFIX    e = fexp(maxval(abs(x))) (the expression instead of the local; control)
!   -DNORET  without the early return;  -DNOSUM  without s and the early return
!   with NOSUM: -DPLAIN  amax = t(1) + 1.0 (no maxval);  -DVOL  amax declared volatile (control)
!               -DMAXT   amax = maxval(t) (no abs, no copy);  -DMAX2  amax = max(abs(t(1)), abs(t(2)))
!               -DLOCALF the callee is a procedure of this module (fexp_here) instead of min_fp
module min_k
    use, intrinsic :: iso_fortran_env, only : real32, int32
    use min_fp, only : fexp
    implicit none
contains
    subroutine kexp(t, e)
!$omp declare target
        real(real32), intent(in) :: t(6)
        integer, intent(out) :: e
        real(real32) :: x(6), amax, s
#ifdef VOL
        volatile :: amax
#endif
        x = t
#if defined(PLAIN)
        amax = t(1) + 1.0
#elif defined(MAXT)
        amax = maxval(t)
#elif defined(MAX2)
        amax = max(abs(t(1)), abs(t(2)))
#elif !defined(FIX)
        amax = maxval(abs(x))
#endif
        e = -1000
#ifndef NOSUM
        s = sum(abs(x))
#ifndef NORET
        if (s == 0.0) return
#endif
#endif
#if defined(FIX)
        e = fexp(maxval(abs(x)))
#elif defined(LOCALF)
        e = fexp_here(amax)
#else
        e = fexp(amax)
#endif
    end subroutine kexp

    function fexp_here(x) result(e)
!$omp declare target
        real(real32), intent(in) :: x
        integer :: e
        e = int(ibits(transfer(x, 0_int32), 23, 8)) - 126
    end function fexp_here
end module min_k
