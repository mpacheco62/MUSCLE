! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (a), stack filler (own file): a local array filled with v and passed to sink, compiled apart.
subroutine dirty(v)
!$omp declare target
    use, intrinsic :: iso_fortran_env, only : real32
    implicit none
    real(real32), intent(in) :: v
    real(real32) :: a(256)
    integer :: i
    interface
        subroutine sink(a, n)
!$omp declare target
            import :: real32
            integer, intent(in) :: n
            real(real32), intent(inout) :: a(n)
        end subroutine sink
    end interface
    do i = 1, 256
        a(i) = v
    end do
    call sink(a, 256)
end subroutine dirty
subroutine sink(a, n)
!$omp declare target
    use, intrinsic :: iso_fortran_env, only : real32
    implicit none
    integer, intent(in) :: n
    real(real32), intent(inout) :: a(n)
    a(1) = a(1) + a(n)
end subroutine sink
