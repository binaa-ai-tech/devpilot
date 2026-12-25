# Show the order status label

## User story
As a customer I want to read my order's status in plain words so that I know what happens next.

## Context
The order page (`/orders/:id`) shows the raw `status` string from `GET /api/v1/orders/{id}`. The API returns exactly
one of `PAID`, `SHIPPED`, `CANCELLED`; a future version may add more. No API or database change.

## Acceptance criteria
- AC-1: Given status `PAID`, when the order page loads, then it shows "Paid". `SHIPPED` shows "Shipped" and
  `CANCELLED` shows "Cancelled".
- AC-2: Given any other status value, when the page loads, then it shows "Unknown" and the page still works.
- AC-3: Given a screen reader, when it reads the status, then it announces "Order status: Paid" (or the matching label).

## Out of scope
Translations, status history, colours.
