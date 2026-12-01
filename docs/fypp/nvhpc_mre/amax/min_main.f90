! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (a), driver: kexp on the device and on the host for NP vectors; before each device call a stack
! array is filled with a chosen value (0, 2^40) and handed to a routine compiled apart, so that stale stack is visible.
program min_main
    use, intrinsic :: iso_fortran_env, only : real32
    use min_k, only : kexp
    implicit none
    integer, parameter :: NP = 64
    real(real32) :: x(6, NP), fill(2)
    integer :: ed(2, NP), eh(NP), i, j, c

    fill = [0.0, 2.0**40]
    do i = 1, NP
        do j = 1, 6
            x(j, i) = 100.0*(1.0 + sin(real(7*i + 3*j*j)))
        end do
    end do
    do c = 1, 2
        !$omp target teams distribute parallel do map(to: x, fill, c) map(tofrom: ed)
        do i = 1, NP
            ed(c, i) = point(fill(c), x(:, i))
        end do
    end do
    do i = 1, NP
        call kexp(x(:, i), eh(i))
    end do
    print '(a, 6i5)', ' host   e(1:6):', eh(1:6)
    do c = 1, 2
        print '(a, es9.2, a, 6i5, a, i3, a, i3)', ' device fill', fill(c), ' e(1:6):', ed(c, 1:6), '   wrong:', &
            count(ed(c, :) /= eh), ' of', NP
    end do
contains
    function point(v, t) result(e)
!$omp declare target
        real(real32), intent(in) :: v, t(6)
        integer :: e
        call dirty(v)
        call kexp(t, e)
    end function point
end program min_main
