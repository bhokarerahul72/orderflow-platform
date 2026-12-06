# Business requirements specification

## 1. Document control

| Field | Value |
|---|---|
| Product | OrderFlow – Event-Driven Order & Inventory Management System |
| Version | 1.0 – baseline for implementation |
| Audience | Product, engineering, QA, portfolio reviewers |
| Status | Proposed baseline; scope decisions are recorded in the project charter |

## 2. Business context

An online retailer accepts orders while inventory is maintained by a separate operational capability. Orders may arrive concurrently, messages may be delivered more than once, and a service or broker may be temporarily unavailable. The system must avoid overselling while allowing order intake and inventory processing to evolve independently.

## 3. Objectives and measures

| Objective | Measure of success |
|---|---|
| Prevent overselling | Available stock is never negative, including concurrent reservation attempts |
| Give timely order feedback | Orders reach a terminal state after inventory outcome is processed |
| Preserve work through outages | Committed outbox records are eventually published after broker recovery |
| Make operations understandable | UI and order API expose current status; logs share a correlation ID |
| Enable reproducible evaluation | A new developer can run the stack and execute the documented demo flow |

## 4. Stakeholders and users

- **Operations user:** creates orders and replenishes stock in the demo.
- **Customer representative:** reviews order status and details.
- **System operator:** monitors service health, failed messages, and processing logs.
- **Developer/reviewer:** runs, reads, and evaluates the implementation.

## 5. Scope

### In scope

Product read view; inventory read and replenishment; order creation and history; asynchronous inventory reservation; confirmation/rejection; duplicate-safe processing; local demo UI; API and event documentation; containerized local execution; basic service health and logs.

### Out of scope

Payments, shipping, returns, customer login, pricing/tax calculation, multi-warehouse fulfillment, supplier procurement, real-time push notifications, production-grade IAM integration, and live cloud deployment.

## 6. Functional requirements

| ID | Requirement | Priority | Acceptance evidence |
|---|---|---:|---|
| BR-01 | The user can view seeded products and their available stock. | Must | Product/inventory screen shows product ID, name, and availability. |
| BR-02 | The user can replenish stock for a known product. | Must | Valid positive quantity increases stock; invalid quantity is rejected. |
| BR-03 | The user can submit an order with a customer ID and one or more product quantities. | Must | Valid request creates a uniquely identified `PENDING_INVENTORY` order. |
| BR-04 | The API validates nonempty items, positive quantities, and supported product IDs. | Must | Invalid requests return a consistent 4xx error and create no order. |
| BR-05 | The system requests inventory reservation asynchronously after order creation. | Must | `OrderCreated` is published through the outbox and consumed by Inventory Service. |
| BR-06 | Inventory Service reserves every line atomically within its own database transaction. | Must | All lines reserve or none reserve for an order; stock never becomes negative. |
| BR-07 | Order Service records the reservation outcome and transitions the order to `CONFIRMED` or `REJECTED`. | Must | Outcome event updates order status and rejection reason where applicable. |
| BR-08 | A user can list orders and inspect order lines, timestamps, and status. | Must | List/detail API and UI show the same persisted state. |
| BR-09 | Repeated processing of the same event has no additional business effect. | Must | Duplicate event leaves reservation and order result unchanged. |
| BR-10 | A caller can safely retry order creation with an idempotency key. | Should | Same key and payload returns the original order; conflicting payload is rejected. |
| BR-11 | Operators can identify messages by correlation ID and inspect service health. | Should | Correlation appears in logs; health endpoints report dependencies/readiness. |
| BR-12 | Failed event processing can be retried and ultimately isolated for investigation. | Should | Retry/DLT behavior and replay procedure are documented. |
| BR-13 | The complete demo environment can be started locally. | Must | Compose startup, seed data, and example user journey work from documented steps. |

## 7. Business rules

1. Order line quantity must be a positive integer.
2. An order must contain at least one line and reference known products.
3. Each order has a unique order ID and customer ID supplied by the caller for this demo.
4. An order is not confirmed until Inventory Service reports a successful reservation.
5. A reservation is all-or-nothing across the lines in one order.
6. Available quantity equals on-hand quantity minus reserved quantity; it cannot be negative.
7. A reservation is uniquely associated with an order and is applied at most once.
8. Terminal order states are `CONFIRMED` and `REJECTED`; duplicate or stale events cannot reverse them.
9. A rejected order does not reduce available stock.
10. A repeated idempotency key with the same canonical request returns the first result; reuse with a different request is a conflict.

## 8. Order lifecycle

| Current state | Event/action | Next state |
|---|---|---|
| — | Order accepted and persisted | `PENDING_INVENTORY` |
| `PENDING_INVENTORY` | All lines reserved | `CONFIRMED` |
| `PENDING_INVENTORY` | Any line unavailable or product invalid | `REJECTED` |
| `CONFIRMED` | Duplicate outcome event | `CONFIRMED` |
| `REJECTED` | Duplicate outcome event | `REJECTED` |

## 9. Non-functional requirements

- **Consistency:** no negative stock; each service owns its data; cross-service consistency is eventual.
- **Reliability:** persist event intent in the same local transaction as its business change; retry transient failures; preserve failed messages.
- **Performance target:** on a developer laptop with local containers, ordinary API reads and order submission should respond within 1 second excluding asynchronous finalization. This is a demonstration target, not an SLA.
- **Security:** validate input; do not expose database credentials in source; use configuration/environment variables; apply a documented local security boundary. No sensitive payment or personal data is required.
- **Maintainability:** isolate domain rules from web and messaging frameworks; version event schemas; publish OpenAPI.
- **Accessibility/usability:** clear pending, successful, rejected, and error states; keyboard-operable forms and semantic labels.
- **Observability:** structured logs, health/readiness endpoints, correlation ID, and metrics for outbox lag and message failures where practical.
- **Portability:** Java 21, Maven, Node LTS, Docker Compose; cloud-specific deployment remains optional.

## 10. Key scenarios

### S1 — successful order

Given sufficient stock for every line, when the user submits an order, the API returns the order ID and pending status; Inventory Service reserves the requested quantities; Order Service records `CONFIRMED`; the UI displays the result.

### S2 — insufficient stock

Given one requested line exceeds availability, when the user submits the order, Inventory Service reserves none of the lines, emits a rejection outcome with a safe reason, and Order Service records `REJECTED`.

### S3 — concurrent requests

Given stock of one unit and two simultaneous requests for that product, exactly one reservation succeeds and the other is rejected; available stock remains zero.

### S4 — duplicate delivery

Given an already processed `OrderCreated` event, when it is delivered again, the deduplication record prevents a second reservation and the same outcome is returned or safely re-emitted.

### S5 — broker outage

Given an order transaction commits while Kafka is unavailable, the outbox record remains pending and is published after connectivity returns.

## 11. Release acceptance

Release is accepted when all Must requirements are demonstrable from a clean local start, API contracts and diagrams agree with implementation, and review finds no unresolved correctness issue in stock reservation, idempotency, or outbox handling.

