! SPDX-License-Identifier: GPL-3.0-or-later
! Reproducer (a), extra forms for the PTX only (opt_min2.sh): which uses of a local set by a reduction intrinsic keep
! the reduction in device code? Each routine returns its result through r or e.
module min_k2
    use, intrinsic :: iso_fortran_env, only : real32, int32
    use min_fp, only : fexp
    implicit none
contains
    subroutine k_ret(t, r)
        ! amax = maxval(abs(t)) returned directly (no call)
!$omp declare target
        real(real32), intent(in) :: t(6)
        real(real32), intent(out) :: r
        real(real32) :: amax
        amax = maxval(abs(t))
        r = amax
    end subroutine k_ret

    subroutine k_expr(t, e)
        ! the local inside an expression argument: fexp(amax + 0.5)
!$omp declare target
        real(real32), intent(in) :: t(6)
        integer, intent(out) :: e
        real(real32) :: amax
        amax = maxval(abs(t))
        e = fexp(amax + 0.5)
    end subroutine k_expr

    subroutine k_both(t, e, r)
        ! the local passed by reference and also returned
!$omp declare target
        real(real32), intent(in) :: t(6)
        integer, intent(out) :: e
        real(real32), intent(out) :: r
        real(real32) :: amax
        amax = maxval(abs(t))
        e = fexp(amax)
        r = amax
    end subroutine k_both

    subroutine k_minval(t, e)
        ! minval instead of maxval
!$omp declare target
        real(real32), intent(in) :: t(6)
        integer, intent(out) :: e
        real(real32) :: amin
        amin = minval(abs(t))
        e = fexp(amin)
    end subroutine k_minval

    subroutine k_sum(t, e)
        ! sum instead of maxval
!$omp declare target
        real(real32), intent(in) :: t(6)
        integer, intent(out) :: e
        real(real32) :: s
        s = sum(abs(t))
        e = fexp(s)
    end subroutine k_sum

    subroutine k_loop(t, e)
        ! the maximum written as an explicit loop
!$omp declare target
        real(real32), intent(in) :: t(6)
        integer, intent(out) :: e
        real(real32) :: amax
        integer :: i
        amax = 0.0
        do i = 1, 6
            amax = max(amax, abs(t(i)))
        end do
        e = fexp(amax)
    end subroutine k_loop

    subroutine k_acc(t, e)
        ! the same as the bug form with an OpenACC routine directive instead of OpenMP (compiled with -acc only)
#ifdef ACC
!$acc routine seq
#else
!$omp declare target
#endif
        real(real32), intent(in) :: t(6)
        integer, intent(out) :: e
        real(real32) :: amax
        amax = maxval(abs(t))
        e = fexp(amax)
    end subroutine k_acc
end module min_k2
