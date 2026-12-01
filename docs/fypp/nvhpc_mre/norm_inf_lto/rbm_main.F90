! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (b), part 2 (test flags): per point (a 9x9 diagonally dominant matrix), s = sum(abs(a)), then inv99
! (module rbm_inv, compiled apart) with kappa, then m = maxval(abs(a)); on the device and on the host. Expected: the
! device kappa equals the host kappa up to rounding (the inverse is bitwise equal). With device LTO, kappa is wrong at
! many points. cpp: -DNOSUM (no sum before inv99), -DNOMAX (no maxval after it); controls.
module rbm_point
    use rbm_inv, only : sp, inv99
    implicit none
    private
    integer, parameter, public :: NOUT = 84
    public :: point
contains
    pure subroutine point(x, out)
!$omp declare target
        real(sp), intent(in) :: x(81)
        real(sp), intent(out) :: out(NOUT)
        real(sp) :: a(9, 9), ainv(9, 9), kappa
        out = 0.0_sp
        a = reshape(x, [9, 9])
#ifndef NOSUM
        out(1) = sum(abs(a))
#endif
        call inv99(a, ainv, kappa)
        out(2) = kappa
#ifndef NOMAX
        out(3) = maxval(abs(a))
#endif
        out(4:84) = reshape(ainv, [81])
    end subroutine point
end module rbm_point

program rbm_main
    use, intrinsic :: iso_fortran_env, only : dp => real64, i8 => int64
    use rbm_inv, only : sp, norm_inf
    use rbm_point, only : NOUT, point
    implicit none
    integer, parameter :: NPTS = 32
    real(sp) :: x(81, NPTS), out_t(NOUT, NPTS), out_c(NOUT, NPTS), a(9, 9), na(NPTS)
    integer(i8) :: state
    integer :: i, j, nbad

    ! Park-Miller (48271, 2^31 - 1) numbers in (-1/4, 1/4), plus 2 on the diagonal: diagonally dominant
    state = 20261103_i8
    do i = 1, NPTS
        do j = 1, 81
            state = mod(48271_i8*state, 2147483647_i8)
            x(j, i) = real(0.25_dp*(2.0_dp*real(state, dp)/2147483647.0_dp - 1.0_dp), sp)
        end do
        a = reshape(x(:, i), [9, 9])
        do j = 1, 9
            a(j, j) = a(j, j) + 2.0_sp
        end do
        x(:, i) = reshape(a, [81])
        na(i) = norm_inf(a)
    end do
    !$omp target teams distribute parallel do map(to: x) map(from: out_t)
    do i = 1, NPTS
        call point(x(:, i), out_t(:, i))
    end do
    !$omp end target teams distribute parallel do
    do i = 1, NPTS
        call point(x(:, i), out_c(:, i))
    end do
    nbad = count(abs(out_t(2, :) - out_c(2, :)) > 1.0e-4_sp*out_c(2, :))
    print '(a, i3, a, i3, a, es10.2)', ' kappa: points off by > 1e-4 rel:', nbad, ' of', NPTS, '   max rel:', &
        maxval(abs(out_t(2, :) - out_c(2, :))/out_c(2, :))
    print '(a, es10.2)', ' inverse: max |device - host|:', maxval(abs(out_t(4:, :) - out_c(4:, :)))
    do i = 1, NPTS
        if (abs(out_t(2, i) - out_c(2, i)) > 1.0e-4_sp*out_c(2, i)) then
            print '(a, i3, 2(a, es14.6), a, es14.6, a, es14.6, a)', ' first wrong point', i, ': kappa device', &
                out_t(2, i), &
                ' host', out_c(2, i), '; |A|_inf implied by the device kappa', &
                out_t(2, i)/(out_c(2, i)/na(i)), ' (true', na(i), ')'
            exit
        end if
    end do
end program rbm_main
