# Domain-driven design and interaction design

## 1. Domain framing

**Core domain:** allocate finite inventory to customer orders without overselling while exposing a trustworthy order lifecycle.

**Supporting subdomains:** product reference data, operational dashboard, event transport, observability.

### Bounded contexts

| Context | Owner | Ubiquitous language |
|---|---|---|
| Ordering | Order Service | Order, Order Line, Pending Inventory, Confirmed, Rejected, Idempotency Key |
| Inventory | Inventory Service | Product, Stock Item, Available Quantity, Reservation, Replenishment |
| Operations UI | Frontend | Order Queue, Inventory, Reservation Outcome |

The Order Service stores product IDs and requested quantities as a snapshot, not an inventory entity reference. The Inventory Service owns availability and reservation decisions. Contexts integrate through versioned events and REST read contracts.

## 2. Aggregates and invariants

### Order aggregate

- Root: `Order`.
- Entities: `OrderLine`.
- Value objects: `OrderId`, `CustomerId`, `ProductId`, `Quantity`, `OrderStatus`.
- Invariants: nonempty lines; positive quantities; unique order ID; legal status transition; terminal states do not reverse; one result per reservation outcome.
- Repository: `OrderRepository`.

### Inventory aggregate

- Root: `StockItem` (one per product) and `Reservation` (one per order request).
- Entities: `ReservationLine`.
- Value objects: `ProductId`, `Quantity`, `ReservationId`, `ReservationStatus`.
- Invariants: on-hand and reserved are nonnegative; reserved never exceeds on-hand; one order can be reserved at most once; multi-line reservation is all-or-nothing.
- Repository: `StockRepository`, `ReservationRepository`.
- Multi-item consistency is enforced in one Inventory Service transaction, locking rows in a stable order. The aggregate boundary is a transaction boundary for a reservation command, while each stock item retains its own invariant.

## 3. Domain services and policies

- `OrderPlacementService`: validates request-level rules, creates order and outbox event.
- `InventoryReservationService`: coordinates stock checks and reservation creation in one local transaction.
- `OrderOutcomePolicy`: maps inventory outcome to legal order transition.
- `IdempotencyPolicy`: maps key plus canonical request hash to first accepted result.
- `OutboxPublisher`: infrastructure adapter, not domain logic.
- `EventDeduplicator`: persistence-backed consumer support.

## 4. State models

```mermaid
stateDiagram-v2
  [*] --> PENDING_INVENTORY: order accepted
  PENDING_INVENTORY --> CONFIRMED: InventoryReserved
  PENDING_INVENTORY --> REJECTED: InventoryRejected
  CONFIRMED --> CONFIRMED: duplicate outcome ignored
  REJECTED --> REJECTED: duplicate outcome ignored
```

```mermaid
stateDiagram-v2
  [*] --> AVAILABLE: stock initialized
  AVAILABLE --> RESERVED: reservation succeeds
  RESERVED --> RESERVED: further valid reservation
  AVAILABLE --> AVAILABLE: replenishment
  RESERVED --> RESERVED: replenishment
  note right of RESERVED
    0 <= reserved <= onHand
    available = onHand - reserved
  end note
```

## 5. Domain event definitions

| Event | Meaning | Data needed |
|---|---|---|
| `OrderCreated` | An accepted order is ready for inventory evaluation. | event ID, schema version, order ID, lines, occurred time, correlation ID |
| `InventoryReserved` | All requested quantities were reserved. | event ID, order ID, reservation ID, lines, occurred time, correlation ID |
| `InventoryRejected` | The reservation could not be fulfilled and no lines were reserved. | event ID, order ID, stable reason code, affected product IDs, occurred time, correlation ID |
| `InventoryAdjusted` | Stock was replenished by an authorized demo operation. | event ID, product ID, adjustment quantity, occurred time, correlation ID |

Events describe facts that have already committed in the producing context. Event payloads carry identifiers and immutable business facts, not persistence entities.

## 6. Class diagram

```mermaid
classDiagram
  class Order {
    +OrderId id
    +CustomerId customerId
    +OrderStatus status
    +Instant createdAt
    +List~OrderLine~ lines
    +confirm(ReservationId)
    +reject(RejectionCode)
  }
  class OrderLine {
    +ProductId productId
    +Quantity quantity
  }
  class OrderPlacementService {
    +placeOrder(command, idempotencyKey) Order
  }
  class OrderRepository {
    <<interface>>
    +save(Order)
    +findById(OrderId) Order
  }
  class OrderEventHandler {
    +onInventoryReserved(event)
    +onInventoryRejected(event)
  }
  class OutboxEvent {
    +UUID eventId
    +String eventType
    +int schemaVersion
    +String payload
    +Instant publishedAt
  }
  class StockItem {
    +ProductId productId
    +int onHand
    +int reserved
    +available() int
    +reserve(Quantity)
    +replenish(Quantity)
  }
  class Reservation {
    +ReservationId id
    +OrderId orderId
    +ReservationStatus status
    +List~ReservationLine~ lines
  }
  class ReservationLine {
    +ProductId productId
    +Quantity quantity
  }
  class InventoryReservationService {
    +reserve(OrderCreated) ReservationOutcome
  }
  class StockRepository {
    <<interface>>
    +lockAllInProductOrder(List~ProductId~) List~StockItem~
    +saveAll(List~StockItem~)
  }
  class ReservationRepository {
    <<interface>>
    +findByOrderId(OrderId) Reservation
    +save(Reservation)
  }
  Order "1" *-- "1..*" OrderLine
  Reservation "1" *-- "1..*" ReservationLine
  OrderPlacementService --> OrderRepository
  OrderPlacementService --> OutboxEvent
  OrderEventHandler --> OrderRepository
  InventoryReservationService --> StockRepository
  InventoryReservationService --> ReservationRepository
  InventoryReservationService --> OutboxEvent
```

## 7. Sequence diagram: successful order

```mermaid
sequenceDiagram
  actor User
  participant UI as React UI
  participant OS as Order Service
  participant ODB as Order DB
  participant K as Kafka
  participant IS as Inventory Service
  participant IDB as Inventory DB
  User->>UI: Submit order + idempotency key
  UI->>OS: POST /api/v1/orders
  OS->>ODB: Save order PENDING + outbox in transaction
  ODB-->>OS: Commit
  OS-->>UI: 201 Created (PENDING_INVENTORY)
  OS->>K: Publish OrderCreated from outbox
  K->>IS: Deliver OrderCreated
  IS->>IDB: Deduplicate, reserve all lines, save reservation + outbox
  IDB-->>IS: Commit
  IS->>K: Publish InventoryReserved from outbox
  K->>OS: Deliver InventoryReserved
  OS->>ODB: Deduplicate + transition order to CONFIRMED
  ODB-->>OS: Commit
  UI->>OS: GET order status (poll)
  OS-->>UI: CONFIRMED
```

## 8. Sequence diagram: insufficient stock and duplicate delivery

```mermaid
sequenceDiagram
  participant K as Kafka
  participant IS as Inventory Service
  participant IDB as Inventory DB
  participant OS as Order Service
  participant ODB as Order DB
  K->>IS: OrderCreated (eventId E1)
  IS->>IDB: Check dedupe + lock requested stock
  IDB-->>IS: One line unavailable; no stock changed
  IS->>IDB: Record processed E1 + rejection outbox
  IDB-->>IS: Commit
  IS-->>K: Publish InventoryRejected
  K->>OS: InventoryRejected
  OS->>ODB: Record event + transition PENDING to REJECTED
  ODB-->>OS: Commit
  K->>IS: Redeliver OrderCreated E1
  IS->>IDB: Check processed_events(E1)
  IDB-->>IS: Already processed; no new reservation
```

## 9. Error and transition handling

- Invalid order command: reject before persistence; return field-specific 400.
- Unknown product: inventory produces stable rejection; no stock mutations.
- Insufficient stock: produce rejection; no partial reservation.
- Duplicate event: return safely without repeating effects; acknowledge only after DB commit.
- Out-of-order/duplicate outcome: order transition policy ignores an already applied terminal result and records the event ID.
- Unexpected event schema: reject into DLT with metadata; do not silently acknowledge.
- Transient infrastructure error: retry with backoff; database transaction rolls back and Kafka offset is not committed.

## 10. DDD implementation package guide

Per service, organize around domain behavior rather than technical layer alone:

```text
<service>/
  domain/          aggregates, value objects, policies, domain events
  application/     commands, queries, use cases, ports
  adapter/in/web/  REST controllers and DTO mapping
  adapter/in/kafka/consumers and event mapping
  adapter/out/db/  JPA entities, repositories, migrations
  adapter/out/kafka/outbox relay and producer
  config/          framework wiring and observability
```

Keep transport DTOs and persistence entities outside the domain model. Domain decisions should be unit-testable without Spring or Kafka.

