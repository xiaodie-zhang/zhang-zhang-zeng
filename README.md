# RacePulse

A real-time Formula 1 racing data platform prototype based on [OpenF1](https://openf1.org), implementing a complete pipeline of **Data Acquisition → Persistence → Subscription → Real-Time Distribution → Historical Query and Replay**, while serving two types of heterogeneous consumers: racing enthusiasts (GUI) and third-party developers (API).

## Core Features

- **Data Acquisition**: Retrieves telemetry (Speed/Throttle/Brake/Gear/RPM), track positions, lap and sector timing, standings, pit stops, weather conditions, and race-control events (red flags/safety cars) from OpenF1. All acquired data is normalized and persistently stored.
- **On-Demand Subscriptions**: GUI users and API developers can create their own subscription rules based on data types, racing sessions, and drivers. The server filters incoming data according to subscriptions and delivers only matching data subsets (the core of R7).
- **Real-Time Distribution**: Uses WebSocket and an in-process pub/sub message bus. The replay engine reproduces historical racing sessions according to their original timing to simulate an ongoing race.
- **Historical Query and Replay**: Supports lap time comparisons, single-lap telemetry analysis, weather timelines, and race-control events.
- **Developer API**: Provides REST and WebSocket interfaces with API Key authentication (stored as SHA-256 hashes).
- **Account and Role Management**: Supports two roles with different permissions: racing enthusiasts (GUI) and developers (API Key). Provides profile management, password modification, and account deletion with cascading deletion of subscriptions and API keys.

## Directory Structure

```
server/   Node.js + TypeScript (Fastify) backend
web/      React + Vite + Recharts frontend
docs/     architecture.md (architecture documentation)
          demo-script.md (project demonstration script)
```

## Quick Start

Requires Node.js >= 22 (uses the built-in `node:sqlite` module, with no external database required).

### Option 1: Single-Process Deployment

```bash
npm install
npm run seed -- --year 2024 --country Monaco --type Race --drivers 6   # Populate historical data (skip if already populated)
npm run deploy        # Build the frontend and start the backend, which serves both the web application and APIs
```

Open **http://localhost:4000**.

Guests can directly browse historical data, including lap times, telemetry, circuit maps, weather conditions, and race-control events.

After registration and login, consumers can access real-time race replay, create subscriptions, and use developer APIs according to their roles.

The entire application runs in a single process at a single address. The frontend pages, `/api`, and `/ws` are all served by the backend.

### Option 2: Separate Frontend and Backend Development (Hot Reload)

```bash
npm install
npm run dev:server     # Backend: port 4000
npm run dev:web        # Frontend: port 5173 (proxies /api and /ws to the backend)
```

Open http://localhost:5173.

## Common Commands

| Command | Description |
|---|---|
| `npm test` | Run backend unit tests (Vitest) |
| `npm run seed -- ...` | Populate historical data from OpenF1 |
| `npm run replay` | Run command-line replay (optional, for demonstrations) |
| `npm run dev:server` / `npm run dev:web` | Start the backend / frontend development server |

> Historical data retrieved during the seeding process is cached in `server/data/cache/`. Repeatedly seeding the same session uses the cached data instead of sending additional requests to OpenF1.

## Technology Stack

- **Backend**: Node.js + TypeScript + Fastify + WebSocket + `node:sqlite` (built-in, with no external database dependencies).
- **Frontend**: React + Vite + Recharts.
- **Authentication**: JWT for GUI users and API Keys for third-party developers (SHA-256 hashing).
- **Real-Time Communication**: WebSocket + in-process pub/sub message bus (replaceable with Redis or NATS; see the architecture documentation).
