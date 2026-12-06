# OrderFlow project charter

## Purpose

OrderFlow is a portfolio-grade event-driven order and inventory management system. It demonstrates senior Java full-stack engineering through a small, end-to-end business workflow and explicit treatment of distributed consistency, concurrency, reliability, and operational visibility.

## Business brief

An online retailer must accept customer orders while preventing overselling. Order processing and inventory are owned by separate services and databases, so a single database transaction cannot cover the full workflow. OrderFlow accepts an order, reserves stock asynchronously, then confirms or rejects the order based on the inventory result.

## Intended audience and value

- Retail operations staff can create orders, inspect inventory, and follow order progress.
- Interviewers can inspect a runnable system and its documented design decisions.
- Developers can run the complete stack locally with Docker Compose and seed data.

## Product outcomes

1. A user can create an order for one or more products.
2. The order begins in `PENDING_INVENTORY` and reaches `CONFIRMED` or `REJECTED` asynchronously.
3. Available stock is reserved at most once per order, including under duplicate event delivery and concurrent requests.
4. The UI displays the current order state and inventory levels.
5. A new developer can start the application locally from the README.

## Feature decisions

### In the first release

- Product catalog read view with seeded products.
- Inventory view and a stock replenishment operation for demo/admin use.
- Create orders containing multiple product lines; validate quantities and product identifiers.
- Order list, order detail, and status refresh.
- Two independently runnable business services: Order Service and Inventory Service.
- Kafka choreography: `OrderCreated` → `InventoryReserved` or `InventoryRejected` → order status update.
- PostgreSQL database per service; transactional outbox for reliable publication; idempotent consumers and reservation records.
- Optimistic or conditional stock update so available quantity never falls below zero.
- Correlation identifiers, structured logs, health endpoints, retry policy, and dead-letter topic.
- React + TypeScript operations dashboard; OpenAPI docs; Docker Compose local environment; CI workflow.

### Explicitly deferred

Payments, shipping, refunds, customer accounts, multi-warehouse allocation, price management, product editing, user registration, production identity provider, Redis caching, Kubernetes, and live AWS deployment. AWS deployment architecture is documented, while initial implementation remains locally runnable and cost-free.

## Acceptance criteria

- A successful stock reservation eventually confirms the order and decrements available stock exactly once.
- An insufficient-stock result eventually rejects the order without making stock negative.
- Re-delivery of the same event does not create another reservation or change the final result.
- Retrying a create-order request with the same idempotency key does not create a duplicate order.
- Service or broker interruption does not silently lose a committed event; pending outbox messages are sent after recovery.
- The user can see order state transitions in the UI and retrieve equivalent data over REST.
- Local startup, seeded scenario, API examples, and known limitations are documented.

## Delivery sequence

1. Confirm charter and boundaries; create architecture and domain design documents.
2. Establish the service repositories, each with default `main` and a development branch; connect them to the OrderFlow project board.
3. Implement one end-to-end vertical slice with containers, service APIs, Kafka, and UI.
4. Add reliability, security baseline, observability, and automated verification.
5. Review the feature branch, document results, and merge only after checks pass.

## Repository approach

Use separate repositories per independently owned area, coordinated through the existing GitHub Project **OrderFlow**. GitHub profiles do not provide folders that contain nested repositories; the GitHub Project is the umbrella planning board, while repositories remain separate peers under the account.

| Repository | Responsibility |
|---|---|
| `orderflow-order-service` | Java 21/Spring Boot order API, order domain, persistence, Kafka consumer/producer, and service CI. |
| `orderflow-inventory-service` | Java 21/Spring Boot inventory API, stock and reservation domain, persistence, Kafka consumer/producer, and service CI. |
| `orderflow-web` | React/TypeScript operations UI and its CI. |
| `orderflow-platform` | Product-wide requirements and architecture documents, versioned integration contracts, Docker Compose/local startup, end-to-end smoke workflow, and later deployment configuration. |

The OrderFlow GitHub Project should track issues and pull requests from all four repositories. Link the same user-owned project from each repository so it is easy to discover. Keep business logic in the owning service repository; the platform repository coordinates rather than becoming a shared runtime library. The initial backend still contains only two business microservices.

## Assumptions

- The product is a demonstration system, not a production commerce platform.
- A simple seeded product catalog is sufficient; product management is outside the initial scope.
- The initial order API supports one customer identifier and multiple lines.
- Event delivery is at least once. Correctness comes from local transactions, outbox publishing, and idempotent handling rather than claiming end-to-end exactly-once delivery.
- The frontend uses polling for status refresh in the first release; server push can be added later.

