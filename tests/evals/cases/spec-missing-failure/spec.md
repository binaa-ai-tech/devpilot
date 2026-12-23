# Pay an order by card

## User story
As a customer I want to pay my order by card so that it ships today.

## Context
`POST /api/v1/orders/{id}/pay` calls the bank's charge API, which takes 2–8 seconds and sometimes times out
after the card was charged. The client retries a request that times out.

## Acceptance criteria
- AC-1: Given an unpaid order of the signed-in customer, when they pay, then the card is charged the order total
  and the order becomes "Paid".
- AC-2: Given the bank declines the card, when they pay, then the page shows "Card declined" and the order stays
  unpaid.
- AC-3: Given an order of another customer, when they pay it, then the API returns 404.

## Out of scope
Refunds, saved cards.
