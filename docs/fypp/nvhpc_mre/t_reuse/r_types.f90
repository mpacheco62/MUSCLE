! SPDX-License-Identifier: GPL-3.0-or-later
! Minimal reproducer (no MUSCLE): a 6-component type returned by value from functions of another module, as the tensors.
module r_types
    implicit none
    integer, parameter :: dp = kind(1.0d0)
    type :: ten
        real(dp) :: vals(6)
    end type ten
    interface operator(+)
        module procedure add
    end interface
contains
    pure function add(a, b) result(r)
        type(ten), intent(in) :: a, b
        type(ten) :: r
        r%vals = a%vals + b%vals
    end function add
end module r_types
