# Architecture Documentation

This document describes the layered architecture of RacePulse, its core design decisions, and how the platform addresses the high concurrency, high availability, and extensibility objectives (G5) specified in the Requirements Analysis and Specification Document (RASD).

## 1. Layered Architecture

```
  OpenF1 REST API
  (Historical Data / Optional Live Data) ──┐
                                           │
  Replay Engine ───────────────────────────┤
  (Replays Stored Historical Data)         │
                                           ▼
                          ┌──────────────────────────────┐
                          │    Data Source Adapters      │
                          │   openf1 / replay / (live)   │
                          └──────────────┬───────────────┘
                                         │
                              Unified Event Envelope
                                         │
                          ┌──────────────▼───────────────┐
                          │      Ingestion Pipeline      │
                          │ Rate Limiting                │
                          │ Normalization                │
                          │ Batch Persistence            │
                          └──────────────┬───────────────┘
                                         │
                          ┌──────────────▼───────────────┐
                          │        SQLite (WAL)          │
                          │    Demonstration Storage     │
                          │ Production: PostgreSQL /     │
                          │         TimescaleDB          │
                          └──────────────┬───────────────┘
                                         │
                   ┌─────────────────────▼─────────────────────┐
                   │    Pub/Sub Bus + Subscription Matcher     │
                   │         Server-Side Data Filtering        │
                   └───────────┬───────────────────┬───────────┘
                               │                   │
                           WebSocket           WebSocket
                               │                   │
                       ┌───────▼───────┐   ┌───────▼───────┐
                       │  GUI Browser  │   │  API Client   │
                       └───────────────┘   └───────────────┘
```

The architectural layers correspond to the functional requirement (FR) structure defined in the RASD:

| Layer | Related Requirements | Description |
|---|---|---|
| Data Source Adapters | FR1 (Data Acquisition) | Pluggable adapters supporting OpenF1 historical data, replay, and paid live streaming |
| Ingestion Pipeline | FR1, FR2 (Data Management) | Rate limiting, normalization, and batch persistence |
| Storage | FR2, G4 (Historical Data) | Complete data persistence with a schema supporting multi-year retention |
| Subscription Matcher | FR3/FR4 (Subscription Management) | Server-side filtering to avoid redundant data delivery |
| Real-Time Distribution | FR5 | WebSocket-based event delivery |
| Query and Replay | FR6 | Historical data retrieval and analysis |

## 2. Core Design Decisions

### 2.1 Unified Event Envelope (New Data Source Integration, G5)

All data sources are normalized into a common `RaceEvent` structure:

```ts
interface RaceEvent {
  type: 'telemetry' | 'location' | 'lap' | 'position' | 'pit' | 'weather' | 'race_control';
  sessionKey: number;
  meetingKey: number;
  driverNumber: number | null;
  timestamp: number;      // Unix epoch in milliseconds
  data: Record<string, number | string | null>;
}
```

Downstream components, including persistence, subscription matching, distribution, and querying, depend exclusively on this unified data contract.

**Integrating a new data source, such as WEC or IndyCar, only requires the implementation of an additional adapter** that converts incoming data into the `RaceEvent` format. All remaining components can be reused.

### 2.2 Pluggable Data Source Adapters

The free tier of OpenF1 provides access to historical data starting from the 2023 season, with rate limits of 3 requests per second and 30 requests per minute. Live data access requires paid sponsorship, which provides access through MQTT and WebSocket.

Therefore, the platform defines the following adapters:

- **`openf1` Adapter**: Retrieves historical data through the REST API, implementing rate limiting, local caching, and resumable data acquisition.
- **`replay` Adapter**: Replays previously stored data through the event bus according to its original timestamps, **allowing the real-time data pipeline to be demonstrated even when no live race is available**.
- **`live` Adapter (Reserved Extension Point)**: Designed to support MQTT or WebSocket streams available through the paid OpenF1 tier. Integration only requires implementing the same adapter interface.

### 2.3 Subscription Model and Server-Side Filtering (R6/R7, FR3.5)

Each subscription is represented by a filtering predicate:

```ts
{ eventTypes[], sessionKey?, meetingKey?, driverNumber? }
```

Any unspecified filtering dimension is treated as unrestricted.

Subscription matching is performed on the **server side**:

- The event bus indexes subscriptions by `eventType`, applying additional filters only to candidate subscribers.
- Consumers whose subscriptions match an event receive it through WebSocket.
- Consumers whose subscriptions do not match the event receive no corresponding data.

This mechanism ensures that consumers receive only the data included within their subscription scope, avoiding redundant full-stream transmission.

### 2.4 Replay Engine

The replay engine uses multiple cursors, with one streaming query ordered by `ORDER BY ts` for each event type.

Events from different streams are merged and sorted chronologically before being published to the event bus according to the configured `speed` multiplier.

Idle intervals exceeding `skipGapMs` are skipped automatically.

This mechanism allows the platform to simulate an ongoing race at any time and enables the demonstration of subscription filtering independently of the actual Formula 1 racing schedule.

## 3. High Concurrency, High Availability, and Extensibility (G5)

The demonstration prototype operates on a single machine and within a single process, using SQLite and an in-process event bus.

The following architectural evolution paths are proposed to address G5 through **component replacement rather than fundamental system redesign**.

### 3.1 Supporting Tenfold Growth in Concurrent Consumers

| Component | Current Implementation (Prototype) | Scalability Strategy |
|---|---|---|
| API Layer | Single Fastify process | Deploy stateless API nodes behind a load balancer (LB) and horizontally scale to N instances |
| Real-Time Distribution | In-process `EventBus` | Replace the internal event bus with Redis Pub/Sub or NATS as a message broker, allowing multiple nodes to subscribe to shared topics |
| Storage | SQLite | Migrate to PostgreSQL with TimescaleDB for time-series data, introduce read/write separation, and shard data by `session_key` |
| Data Ingestion | Single-process rate-limited acquisition | Deploy independent ingestion services and horizontally scale them by data source or racing session |

The `EventBus` interface exposes only three methods:

- `subscribe`
- `unsubscribe`
- `publish`

Replacing the underlying message broker requires changes only to the implementation of this interface, without modifying the business logic.

### 3.2 Single Point of Failure Isolation

- Stateless API nodes can be independently added or removed. If one node fails, the load balancer removes it from the available pool without affecting the remaining nodes.
- Message brokers and databases can be deployed using replication or clustering mechanisms to eliminate single points of failure.
- Data ingestion, replay, and API services can operate as independent processes, preventing failures in one component from directly affecting the others.

### 3.3 Backpressure Under High Workloads (FR4.4)

The design prioritizes delayed processing over data loss whenever possible.

WebSocket transmission relies on TCP backpressure. When a client consumes data slowly, outgoing data accumulates in socket buffers.

The ingestion layer performs batch database writes to improve persistence efficiency.

In a production deployment, message brokers such as NATS or Redis can be used with appropriate buffering and queueing mechanisms to further accommodate temporary workload peaks.

## 4. Data Retention and Five-Year Historical Access (G4)

- The storage schema organizes data by `session_key`, supporting multiple seasons and years of racing data. Historical queries are indexed by racing session, driver, and lap number.
- OpenF1 provides free historical data **starting from the 2023 season** (approximately four seasons at the time of writing). Therefore, the amount of historical data available for backfilling within the five-year window depends on the actual availability of data from OpenF1.
- The storage schema itself supports data retention for at least five years. Future increases in data volume can be addressed through the partitioning and sharding strategies described above.
- The data backfill scripts support resumable execution and local caching, making them suitable for importing multiple years of historical racing data.

## 5. Security

- **Password Protection**: User passwords are hashed using bcrypt.
- **JWT Authentication**: JSON Web Tokens have a validity period of seven days.
- **API Key Protection**: API keys are stored exclusively as SHA-256 hashes. The complete API key is displayed only once, at the time of creation.
- **Access Control**: All data and subscription interfaces are protected through a unified authentication mechanism supporting either JWT or API Key authentication.

## 6. Testing and Validation

- **Unit Testing**: Vitest is used to test the subscription matcher, data normalizer, rate limiter, and event bus.
- **End-to-End Testing**: Historical data from a real Formula 1 race is imported and replayed. Two WebSocket clients subscribe to different, non-overlapping data subsets. The resulting data streams are verified to ensure that they do not overlap and that no unauthorized data leakage occurs.

For detailed demonstration and validation procedures, refer to Step 4 of [docs/demo-script.md](demo-script.md).
