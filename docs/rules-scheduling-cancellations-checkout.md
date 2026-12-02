# Rules: scheduling, cancellations and checkout

These are the rules the database enforces on its own. Screens built later can't break them.

## No double bookings
- A groomer can't have two booked appointments at the same time. Moving an appointment onto a booked time is refused too.
- **Nail days:** an appointment marked "allow overlap" doesn't block the time, so packed nail days can still be double-booked.
- Cancelled appointments and unconfirmed requests free the time straight away.

## Booking year
Every date belongs to a March-to-February booking year. March 1, 2026 to February 28, 2027 is "2026-27" (Toronto time).

## Day limits
Each staff member can have a **maximum working minutes per day** (for example 480 for 8 hours) and a **maximum cats per day** (for example 5). The booking screens will respect them. They're set in the Step 2 pull request, along with your hours.

## Cancelling: the 48/24-hour policy
| Notice | Fee |
| --- | --- |
| 48 hours or more | Free |
| 24 to 48 hours | 50% of the appointment |
| Under 24 hours | 100% |

1. The client (or staff) first sees the exact amount.
2. They confirm that same amount. If time has passed and the fee went up, they're shown the new amount and asked again, so nobody is ever charged something they didn't see.
3. The appointment is cancelled right away and the time is freed.
4. Any fee is **recorded** as a balance on the client's account. Nothing is charged. Staff can waive or adjust it.
5. A finished cancel record goes on Ellice's request list.

## No-shows
Staff only. A no-show records a 100% fee as a balance, the same way.

## Checkout
Staff tap Done and record each payment: amount and method (cash, debit, credit, e-transfer). A visit can be split, for example $80 debit and $20 cash. The TD terminal still takes the money.

## Morning list
Any appointment that's over but not closed shows on a staff list, so tickets can't pile up.

## Tested
`tests/run_tests.sh` builds a throwaway database from every migration and runs 37 checks: all passed, including that clients can't preview, cancel or change anything that isn't theirs, can't waive their own balance, and can't mark no-shows or close appointments.
