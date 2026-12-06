# Technical specification

## 1. Baseline

| Area | Decision |
|---|---|
| Runtime | Java 21 |
| Backend | Spring Boot 3, Spring MVC, Spring Data JPA, Bean Validation, Spring Kafka |
| Frontend | React, TypeScript, Vite |
| Persistence | PostgreSQL, separate database/schema and credentials per service |
| Messaging | Apache Kafka with versioned JSON event envelopes |
| Build | One Maven build per Java service; npm build per frontend repository |
| Local environment | Docker Compose |
| API contract | REST JSON and OpenAPI 3 |
| Testing strategy | JUnit 5, Spring integration tests, Testcontainers where available, frontend component/build checks |
| Cloud direction | AWS ECS/Fargate, RDS PostgreSQL, MSK or managed Kafka, ALB, CloudWatch; deployment templates are a later increment |

Pin actual supported dependency versions in build files during implementation; avoid floating image tags in release documentation.

## 1.1 Repository boundaries

| Repository | Contents and ownership |
|---|---|
| `orderflow-order-service` | Order bounded context, REST API, order database migrations, Kafka integration, OpenAPI, Dockerfile, service CI. |
| `orderflow-inventory-service` | Inventory bounded context, REST API, inventory database migrations, Kafka integration, OpenAPI, Dockerfile, service CI. |
| `orderflow-web` | React operations UI, API clients, UI CI. |
| `orderflow-platform` | Product-level documentation, event JSON schemas and compatibility rules, Docker Compose, local seed/start scripts, end-to-end smoke workflow, and deployment configuration. |

Cross-repository integration uses published HTTP and event contracts. Each service owns its implementation and can release independently. The platform repository pins compatible image or artifact versions for a reproducible local stack; it does not contain shared business logic. The existing user-owned GitHub Project `OrderFlow` is the planning umbrella: add issues and pull requests from all four repositories and link the project from each repository. GitHub's `default repository` setting only selects where new issues are created by default; it does not constrain which repositories can contribute project items.

## 2. Component topology

```mermaid
flowchart LR
  UI[React operations UI] -->|REST| ORDER[Order Service]
  UI -->|REST| INV[Inventory Service]
  ORDER -->|local transaction| ODB[(Order PostgreSQL)]
  INV -->|local transaction| IDB[(Inventory PostgreSQL)]
  ORDER -->|outbox relay| K[(Kafka)]
  K -->|OrderCreated| INV
  INV -->|outbox relay| K
  K -->|InventoryReserved / InventoryRejected| ORDER
```

The browser talks to the two APIs directly in the local MVP. A reverse proxy or API gateway can be introduced for a deployed environment without changing service ownership. No service reads or writes another service's database.

## 3. Service boundaries

### Order Service

Owns order acceptance, order snapshots, order status, idempotency keys, incoming event deduplication, and the outbound event outbox. It validates basic order structure and product identifiers against the supported catalog contract; Inventory Service remains authoritative for stock availability.

### Inventory Service

Owns products required for the demo, stock levels, reservation records, replenishment, incoming event deduplication, and its outbox. It decides whether all lines can be reserved and performs the decision atomically within its own database.

### Frontend

Owns presentation only. It submits commands through APIs, polls order status at a modest interval while pending, and displays failures. It does not infer or calculate authoritative inventory.

## 4. REST API contracts

Prefix: `/api/v1`.

| Method | Path | Owner | Behavior |
|---|---|---|---|
| `POST` | `/orders` | Order | Create order; accepts `Idempotency-Key`; returns `201` with order snapshot and `Location`. |
| `GET` | `/orders` | Order | Paginated list; filter by `status` and `customerId`; newest first. |
| `GET` | `/orders/{orderId}` | Order | Order detail and lines. |
| `GET` | `/orders/{orderId}/status` | Order | Compact status and last-updated timestamp. |
| `GET` | `/products` | Inventory | Seeded product listing. |
| `GET` | `/inventory` | Inventory | Paginated current stock. |
| `GET` | `/inventory/{productId}` | Inventory | Product stock detail. |
| `POST` | `/inventory/{productId}/adjustments` | Inventory | Demo replenishment command; positive amount only. |
| `GET` | `/actuator/health` | Both | Health; readiness includes required local dependencies. |

Order request:

```json
{
  "customerId": "CUST-1001",
  "items": [
    { "productId": "PROD-101", "quantity": 2 },
    { "productId": "PROD-205", "quantity": 1 }
  ]
}
```

Errors use `application/problem+json` with `type`, `title`, `status`, `detail`, `instance`, and a stable application `code`. Validation errors include field-level violations. Idempotency key reuse with a different request returns `409 Conflict`; unknown IDs return `404`; invalid requests return `400`.

## 5. Event contract

Use a common envelope: `eventId`, `eventType`, `schemaVersion`, `occurredAt`, `correlationId`, `aggregateId`, and `payload`. Timestamps use UTC RFC 3339. IDs are UUIDs. Event schemas are backward-compatible within a version; incompatible changes create a new schema version.

| Topic | Key | Event | Producer → consumer |
|---|---|---|---|
| `order.events.v1` | `orderId` | `OrderCreated` | Order → Inventory |
| `inventory.events.v1` | `orderId` | `InventoryReserved` or `InventoryRejected` | Inventory → Order |

`OrderCreated` payload carries order ID and immutable product/quantity lines. Outcomes carry order ID, reservation ID where successful, and stable rejection code plus affected product IDs on failure. Do not put credentials or unnecessary customer data in events.

Kafka consumer groups are service-specific. Partition by `orderId` to preserve per-order sequencing. Enable producer idempotence; correctness still relies on deduplication because delivery and processing are at least once. Configure bounded retry with backoff and a dead-letter topic per input topic; preserve original headers and error metadata.

## 6. Persistence and transaction design

### Order database

`orders(id, customer_id, status, created_at, updated_at, version)`; `order_items(id, order_id, product_id, quantity)`; `idempotency_records(key, request_hash, order_id, created_at)`; `processed_events(event_id, processed_at)`; `outbox_events(event_id, aggregate_id, event_type, schema_version, payload, occurred_at, published_at, attempts)`.

Create order, lines, idempotency record, and `OrderCreated` outbox row in one transaction. On outcome event, deduplicate by `eventId`, apply only legal transitions, and commit the order change with the processed-event marker.

### Inventory database

`products(id, sku, name, active)`; `inventory(product_id, on_hand, reserved, version)`; `reservations(id, order_id, status, created_at)`; `reservation_items(reservation_id, product_id, quantity)`; `processed_events(event_id, processed_at)`; `outbox_events(...)`.

For a reservation command, lock or conditionally update all affected inventory rows in deterministic product-ID order. First verify every requested item can be fulfilled; then update all rows and create reservation records in one transaction. If any check fails, make no stock changes and persist a rejection outcome to the outbox in the same transaction. Enforce `on_hand >= 0`, `reserved >= 0`, and `reserved <= on_hand` in application logic and database constraints. Available is `on_hand - reserved`.

## 7. Reliability and consistency

- Local atomicity: business state and outbox record commit together.
- Outbox relay: polls unpublished records in bounded batches, publishes, then marks published. A crash after publish but before marking may duplicate delivery; consumer deduplication makes this safe.
- Consumer idempotency: insert `processed_events` marker and apply business effect in one local transaction; a uniqueness constraint arbitrates concurrent duplicates.
- Saga: choreography with explicit terminal outcomes. Reservation timeout/retry policy and manual DLT replay are documented. No order auto-cancel compensation is included in MVP; an expired pending order is an operational follow-up feature.
- Database concurrency: conditional updates or pessimistic row locks, deterministic lock order, and bounded retry for transient serialization/deadlock failures.
- No claim of global exactly-once semantics.

## 8. Security and configuration

Initial local environment is for trusted local use and must be clearly labeled as such. Use environment variables for database/Kafka settings, least-privilege service DB users, CORS restricted to configured UI origin, server-side validation, and no production secrets in sample files. For a hosted release, add OIDC/JWT authentication at the gateway and role-based authorization before exposing operations. Do not store actual payment data.

## 9. Observability and operations

- JSON logs include timestamp, service, level, trace/correlation ID, event ID, and aggregate ID where relevant.
- Propagate correlation ID from request through outbox and Kafka headers.
- Expose liveness/readiness and Micrometer metrics.
- Key metrics: pending outbox count/age, consumer lag, reservation success/rejection counts, retries, DLT count, API latency, DB pool saturation.
- Never log full secrets or unbounded payloads.
- Local DLT recovery: inspect failure metadata, correct cause, replay through documented operator command/process while retaining the original event ID and idempotent semantics.

## 10. Deployment and delivery

Local development uses Compose for the two PostgreSQL databases and Kafka (KRaft mode image); the backend services and frontend run from their own repositories against those dependencies. GitHub Actions build the Java services and frontend and validate event schemas; container-image publishing and end-to-end workflow automation remain planned delivery work. AWS direction is ECS/Fargate behind ALB, RDS, managed Kafka, CloudWatch, secrets manager, and private networking. Cloud deployment is not part of MVP acceptance and must not create paid resources automatically.

## 11. Technical decision log

| Decision | Reason |
|---|---|
| Two business services | Makes ownership and asynchronous consistency visible without needless service count. |
| Separate repositories by area | Demonstrates service ownership and independent changes/releases; the OrderFlow GitHub Project and platform repository coordinate cross-repository work. |
| PostgreSQL per service | Clear persistence ownership and realistic service isolation. |
| Outbox + idempotent consumer | Prevents lost events and duplicate business effects without claiming exactly-once delivery. |
| Choreography-based reservation flow | Small Saga that directly illustrates event-driven coordination. |
| No Redis in initial release | No demonstrated requirement justifies an extra dependency; add only after measured read-cache need. |
| UI polling initially | Easier and reliable local demonstration; SSE/WebSocket can follow without changing domain state. |

