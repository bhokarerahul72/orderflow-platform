# Architecture description document

## 1. Architecture summary

OrderFlow is a small event-driven system built from an Order Service and an Inventory Service. Each service owns its PostgreSQL data and exposes REST endpoints for synchronous user interactions. Kafka carries asynchronous business events. The transactional outbox and idempotent consumers provide reliable at-least-once event processing. A React operations UI presents catalog, inventory, and order status.

## 2. Architecture drivers

1. Never oversell under concurrent requests.
2. Do not confirm an order before stock is reserved.
3. Keep each service independently responsible for its domain data.
4. Recover safely from duplicate delivery and temporary Kafka failure.
5. Keep the portfolio system understandable and runnable locally.

## 3. Context and containers

```mermaid
flowchart TB
  Operator[Operations user] --> Browser[React + TypeScript UI]
  Browser -->|HTTPS/JSON| Order[Order Service]
  Browser -->|HTTPS/JSON| Inventory[Inventory Service]
  Order --> OrderDB[(Order PostgreSQL)]
  Inventory --> InventoryDB[(Inventory PostgreSQL)]
  Order -->|outbox events| Kafka[(Kafka)]
  Kafka -->|OrderCreated| Inventory
  Inventory -->|reservation outcome| Kafka
  Kafka -->|InventoryReserved / InventoryRejected| Order
```

## 4. Component responsibilities

| Component | Owns | Does not own |
|---|---|---|
| UI | Forms, order/inventory views, pending-state refresh | Business decisions, authoritative stock |
| Order Service | Order aggregate, lifecycle, request idempotency, incoming-event dedupe, outbox | Inventory quantity or reservation decision |
| Inventory Service | Product reference data, stock, reservation aggregate, incoming-event dedupe, outbox | Order lifecycle status |
| Kafka | Durable event transport and consumer groups | Business state or global transaction |
| Order DB | Order-owned records | Inventory-owned records |
| Inventory DB | Inventory-owned records | Order-owned records |

## 5. Runtime flow

1. UI posts an order with an idempotency key.
2. Order Service validates and stores the order as `PENDING_INVENTORY`, request fingerprint, and `OrderCreated` outbox event in one DB transaction.
3. Outbox relay sends the event keyed by order ID.
4. Inventory consumer claims the event idempotently. In one inventory DB transaction, it checks all lines, reserves all or none, records the result, and writes an outcome outbox event.
5. Inventory outbox relay publishes `InventoryReserved` or `InventoryRejected`.
6. Order consumer deduplicates the outcome and transitions the order in one local transaction.
7. UI polling GET observes the persisted status.

## 6. Deployment view

### Local

Docker Compose runs the two PostgreSQL instances and Kafka. Run the Order Service and Inventory Service from their repositories with Maven, and run the UI with npm against those dependencies. The inventory service migration seeds known products and stock.

### Future AWS deployment

ALB routes to stateless ECS/Fargate tasks. Services connect to private RDS and managed Kafka endpoints. Secrets Manager holds database and broker credentials. CloudWatch receives logs/metrics. Network policy limits service-to-database access. Infrastructure remains a documented target until explicitly implemented and cost-reviewed.

### Source repositories and project coordination

The system is implemented across four peer repositories: `orderflow-order-service`, `orderflow-inventory-service`, `orderflow-web`, and `orderflow-platform`. Each application repository owns its code, API, CI, and release artifact. The platform repository owns product-wide requirements and diagrams, versioned cross-service event schemas, Compose configuration, and the local end-to-end workflow. The user's GitHub Project named **OrderFlow** tracks issues and pull requests from all four repositories; it is a planning board, not a source-code parent folder.

## 7. Quality attributes

| Attribute | Design response |
|---|---|
| Consistency | Local ACID transactions; asynchronous cross-service state; explicit pending order state. |
| Availability | Services can continue serving owned reads; order remains pending during downstream/broker delay. |
| Reliability | Outbox, retries, DLT, event deduplication, health/readiness, replay procedure. |
| Scalability | Stateless application instances; Kafka partitions keyed by order; DB ownership per service. |
| Security | Input validation, secret externalization, restricted CORS; hosted auth is a pre-release requirement. |
| Modifiability | Domain packages independent of HTTP/Kafka adapters; event versioning; service contracts documented. |
| Testability | Domain unit tests, persistence/concurrency integration tests, event contract tests, end-to-end scenario. |
| Operability | Correlation IDs, structured logs, health and lag/failure metrics. |

## 8. Risks and mitigations

| Risk | Mitigation |
|---|---|
| Outbox relay sends duplicates after a crash | Stable event ID and consumer dedupe in the same transaction as effects. |
| Concurrent reservations deadlock | Sort product IDs before locks; bounded retry; deterministic integration scenario. |
| Order stays pending after a poison event | Retry limit, DLT alert/metric, documented operator replay; future pending-order timeout. |
| Event schema drift | Versioned envelope, compatibility rules, contract checks. |
| UI reads two services with inconsistent timing | Show source and refresh state; order service remains authoritative for order status. |
| Demo security is mistaken for production security | Explicit local-only label; hosted deployment requires OIDC/JWT and authorization. |
| Scope expands into commerce platform | Keep payments, shipping, multi-warehouse, and cloud deployment outside initial acceptance. |

## 9. Architecture decisions

1. **Repositories by area:** makes service ownership and independent changes/releases visible. Cross-repository work is coordinated in the OrderFlow GitHub Project and platform repository.
2. **Two services:** clear bounded contexts with independent persistence.
3. **Choreography Saga:** OrderCreated and inventory outcome events coordinate the process without a central orchestrator.
4. **Transactional outbox:** avoids dual-write gap between database commit and broker publish.
5. **At-least-once transport:** realistic Kafka semantics with idempotent effects.
6. **No gateway in local MVP:** avoids an extra deployable component; a gateway can be added for hosted security and routing.

## 10. Operational scenarios

- **Kafka unavailable:** order commit still persists its outbox; order remains pending; relay retries after recovery.
- **Inventory DB unavailable:** consumer transaction rolls back; message is retried; no success result is emitted.
- **Order DB unavailable while handling outcome:** consumer transaction rolls back; outcome redelivers.
- **Poison message:** bounded retries then DLT; operator diagnoses and replays after correction.
- **Service restart:** health probes recover; unmarked outbox rows and uncommitted Kafka offsets are processed again safely.

