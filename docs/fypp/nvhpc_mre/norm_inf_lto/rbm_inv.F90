! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (b), part 1 (own file, library flags): 9x9 inverse by LU with partial pivoting (LAPACK getrf + getri
! order) and kappa = |A|_inf |A^-1|_inf computed at the end (|.|_inf = largest row sum of |a(i,j)|).
! cpp: -DFIX takes |A|_inf before the factorization (control: same operations, earlier); -DEXPLICIT gives norm_inf an
! explicit-shape dummy A(9,9) instead of the assumed-shape A(:,:); -DNOGETRI stops after the LU (AINV = the factors,
! column interchanges applied); -DNOLU skips everything (AINV = A).
module rbm_inv
    use, intrinsic :: iso_fortran_env, only : sp => real32
    implicit none
    private
    public :: sp, inv99, norm_inf
contains
    pure function norm_inf(A) result(nrm)
!$omp declare target
#ifdef EXPLICIT
        real(sp), intent(in) :: A(9,9)
#else
        real(sp), intent(in) :: A(:,:)
#endif
        real(sp) :: nrm
        real(sp) :: s
        integer :: i, j
        nrm = 0.0_sp
        do i = 1, size(A, 1)
            s = 0.0_sp
            do j = 1, size(A, 2)
                s = s + abs(A(i, j))
            end do
            if (.not. (s <= nrm)) nrm = s
            if (nrm /= nrm) return
        end do
    end function norm_inf

    pure subroutine inv99(A, AINV, KAPPA)
!$omp declare target
        integer, parameter :: N = 9
        real(sp), intent(in)  :: A(N,N)
        real(sp), intent(out) :: AINV(N,N)
        real(sp), intent(out) :: KAPPA
        integer :: ipiv(N), i, j, k, p
        real(sp) :: r, tmp, ajj, s, work(N)
#ifdef FIX
        real(sp) :: anrm

        anrm = norm_inf(A)
#endif
        AINV = A
#ifndef NOLU
        ! P A = L U
        do k = 1, N
            p = k
            do i = k+1, N
                if (abs(AINV(i,k)) > abs(AINV(p,k))) p = i
            end do
            ipiv(k) = p
            if (p /= k) then
                do j = 1, N
                    tmp = AINV(k,j); AINV(k,j) = AINV(p,j); AINV(p,j) = tmp
                end do
            end if
            r = 1.0_sp / AINV(k,k)
            do i = k+1, N
                AINV(i,k) = AINV(i,k) * r
            end do
            do j = k+1, N
                do i = k+1, N
                    AINV(i,j) = AINV(i,j) - AINV(i,k) * AINV(k,j)
                end do
            end do
        end do
#ifndef NOGETRI
        ! inv(U) in place
        do j = 1, N
            AINV(j,j) = 1.0_sp / AINV(j,j)
            ajj = -AINV(j,j)
            do i = 1, j-1
                work(i) = AINV(i,j)
            end do
            do i = 1, j-1
                s = 0.0_sp
                do k = i, j-1
                    s = s + AINV(i,k) * work(k)
                end do
                AINV(i,j) = s * ajj
            end do
        end do
        ! solve inv(A) L = inv(U)
        do j = N-1, 1, -1
            do i = j+1, N
                work(i) = AINV(i,j)
                AINV(i,j) = 0.0_sp
            end do
            do k = j+1, N
                do i = 1, N
                    AINV(i,j) = AINV(i,j) - AINV(i,k) * work(k)
                end do
            end do
        end do
#endif
        ! column interchanges
        do j = N-1, 1, -1
            p = ipiv(j)
            if (p /= j) then
                do i = 1, N
                    tmp = AINV(i,j); AINV(i,j) = AINV(i,p); AINV(i,p) = tmp
                end do
            end if
        end do
#endif
#ifdef FIX
        KAPPA = anrm * norm_inf(AINV)
#else
        KAPPA = norm_inf(A) * norm_inf(AINV)
#endif
    end subroutine inv99
end module rbm_inv
