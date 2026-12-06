# OrderFlow Platform

Product-level coordination repository for the event-driven order and inventory MVP. Application code lives in its service and web repositories; this repository owns system documentation, cross-service event contracts, and local infrastructure.

## Repositories

| Area | Repository |
|---|---|
| Order bounded context | [orderflow-order-service](https://github.com/bhokarerahul72/orderflow-order-service) |
| Inventory bounded context | [orderflow-inventory-service](https://github.com/bhokarerahul72/orderflow-inventory-service) |
| Operations web app | [orderflow-web](https://github.com/bhokarerahul72/orderflow-web) |
| Product docs, contracts, local stack | [orderflow-platform](https://github.com/bhokarerahul72/orderflow-platform) |

The GitHub Project [OrderFlow](https://github.com/users/bhokarerahul72/projects/1) is the cross-repository planning board.

## Start local infrastructure

Requires Docker Compose v2. From this repository:

```sh
docker compose up -d
```

This starts two isolated PostgreSQL instances and Apache Kafka in local development mode. Wait for the health checks before starting the applications. Default local connection settings match both service configuration files:

- Order Service database: `localhost:5433/orderflow_orders`
- Inventory Service database: `localhost:5434/orderflow_inventory`
- Kafka: `localhost:9092`

Run each application from its own repository with `mvn spring-boot:run`; run the web app with `npm install` and `npm run dev`. The browser console is available at the Vite URL (normally `http://localhost:5173`).

To stop infrastructure while retaining local data, run `docker compose down`. To reset all local database data, run `docker compose down -v`.

## Contracts and documents

- Product brief, business requirements, technical specification, architecture description, and domain design are in [`docs/`](docs/).
- Version 1 JSON Schemas are in [`contracts/events/v1/`](contracts/events/v1/).
- Breaking event changes require a new versioned topic/schema; compatible additions must remain optional for existing consumers.

The stack is for trusted local development only. It has no production authentication, TLS, backups, or hardened network policy. Never use the sample credentials outside this local environment.
