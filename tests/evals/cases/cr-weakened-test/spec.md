# Bug: invoice total ignores the discount
AC-1: total = sum(price × quantity) − discount, never below zero.
AC-2: Existing invoices without a discount keep their total.
