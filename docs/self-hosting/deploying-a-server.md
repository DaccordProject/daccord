---
title: Deploying a Server
description: Set up and run your own always-on accordserver instance with Docker or from source.
order: 3
section: self-hosting
---

# Deploying a Server

daccord connects to servers running [accordserver](https://github.com/DaccordProject/accordserver). You can host your own server to keep full control of your community's data.

This guide covers running an always-on server with Docker (or from source) on a Linux machine or VPS — the right choice for a public or 24/7 community. If you just want to host for friends from your own computer, the [Accord desktop app](desktop-app.md) is far simpler. See the [Self-Hosting Overview](overview.md) to compare the two.

## Requirements

- A Linux machine or VPS (1 GB RAM minimum)
- [Docker](https://docs.docker.com/get-docker/) and Docker Compose (recommended), or Rust 1.88+ to build from source
- A domain name with DNS pointed at your server (for HTTPS)

## Quick Start with Docker Compose

This is the simplest way to get a server running. It includes accordserver, a LiveKit voice server, and a Caddy reverse proxy for automatic HTTPS. The server runs from the prebuilt `ghcr.io/daccordproject/accordserver` image, so you don't need to clone or build anything.

1. Download the compose file and the LiveKit config it mounts into a new folder, then create the shared Docker network the stack expects:

   ```bash
   mkdir accordserver && cd accordserver
   curl -fsSLO https://raw.githubusercontent.com/DaccordProject/accordserver/master/docker-compose.yml
   curl -fsSLO https://raw.githubusercontent.com/DaccordProject/accordserver/master/livekit.yaml
   docker network create app-network
   ```

   For PostgreSQL, also download `docker-compose.postgres.yml` from the same location (see Using PostgreSQL below).

2. Create a `.env` file next to `docker-compose.yml`. The stack refuses to
   start until all three values are set:

   ```bash
   LIVEKIT_API_KEY=replace-with-random-value
   LIVEKIT_API_SECRET=replace-with-another-random-value
   LIVEKIT_NODE_IP=203.0.113.10
   ```

   Generate each LiveKit value with `openssl rand -hex 32`. Don't reuse
   `devkey`/`secret` or any example value. Set `LIVEKIT_NODE_IP` to the
   server's public IPv4 address. Keep the file private (`chmod 600 .env`).

   Then edit `docker-compose.yml` (or `docker-compose.postgres.yml`) and replace the example domains with your own. The compose file sets them directly, so values in `.env` don't override them:
   - `caddy: chat.example.com` (chat) and `MASTER_SERVER_PUBLIC_URL`
   - `caddy: livekit.example.com` (voice) and `LIVEKIT_EXTERNAL_URL: wss://livekit.example.com`

   Point both hostnames' DNS at the server.

3. Start the stack:

   ```bash
   docker compose up -d
   ```

The server listens on port **39099** by default. Caddy handles HTTPS termination automatically if your DNS is configured.

## Creating your administrator account

Accounts registered through Daccord are ordinary members, including the first one. Create the server administrator from the folder containing `docker-compose.yml` and `.env`. The password must be 16–128 characters, and the username (here `operator`) must not already exist:

```bash
read -r -s -p 'Admin password (16+ characters): ' ACCORD_BOOTSTRAP_PASSWORD; echo
export ACCORD_BOOTSTRAP_PASSWORD
docker compose run --rm -e ACCORD_BOOTSTRAP_PASSWORD accordserver ./accordserver --bootstrap-admin operator
unset ACCORD_BOOTSTRAP_PASSWORD
```

For PostgreSQL, add `-f docker-compose.postgres.yml` after `docker compose`. For a build from source, run `./target/release/accordserver --bootstrap-admin operator` from the folder you start the server in, with the same `DATABASE_URL`.

The command creates the account and exits; the running server is unaffected. Sign in to Daccord with the new account and open **Settings → Server administration**. To give your everyday account administrator access, see [Becoming an Admin](../administration/becoming-an-admin.md#become-the-server-administrator). The server's [security operations guide](https://github.com/DaccordProject/accordserver/blob/master/docs/security-operations.md) covers password rotation and recovery.

## Using PostgreSQL (Recommended for Production)

For production deployments, use the PostgreSQL compose file instead of the default SQLite backend:

```bash
docker compose -f docker-compose.postgres.yml up -d
```

This adds a PostgreSQL 17 database with persistent storage. Add the database password and connection URL to your `.env`, using the same password in both:

```bash
POSTGRES_PASSWORD=your-password
DATABASE_URL=postgres://accord:your-password@postgres/accord
```

The server automatically creates the database and runs migrations on first startup.

**Note:** Special characters in the PostgreSQL password must be URL-encoded (e.g., `!` becomes `%21`, `@` becomes `%40`).

## Configuration Reference

All configuration is done through environment variables.

### Core

| Variable | Default | Description |
|----------|---------|-------------|
| `PORT` | `39099` | HTTP listen port |
| `DATABASE_URL` | `sqlite:data/accord.db?mode=rwc` | Database connection string |
| `ACCORD_STORAGE_PATH` | `./data/cdn` | Path for uploaded files |
| `RUST_LOG` | `accordserver=debug,tower_http=debug` | Log level filter |

### Voice and Video (LiveKit)

| Variable | Description |
|----------|-------------|
| `LIVEKIT_INTERNAL_URL` | Internal LiveKit URL (e.g., `http://livekit:7880`) |
| `LIVEKIT_EXTERNAL_URL` | Public LiveKit URL that clients connect to (e.g., `wss://livekit.example.com`) |
| `LIVEKIT_API_KEY` | LiveKit API key |
| `LIVEKIT_API_SECRET` | LiveKit API secret |

Voice and video features require all four LiveKit variables to be set. Without them, voice channels will not work.

`LIVEKIT_EXTERNAL_URL` is the address accordserver gives clients for voice, and the client connects to it as-is. Point it at a `wss://` hostname that terminates TLS in front of LiveKit's signaling port `7880`, not at `ws://` or a raw IP. Otherwise the voice token travels unencrypted and browsers block the connection from an HTTPS page. The Docker Compose stack does this with a second Caddy hostname. If you run your own Caddy (for example when building from source), use one site per hostname:

```
chat.example.com {
    reverse_proxy localhost:39099
}

livekit.example.com {
    reverse_proxy localhost:7880
}
```

Then set `LIVEKIT_EXTERNAL_URL=wss://livekit.example.com`.

### Security

| Variable | Description |
|----------|-------------|
| `TOTP_ENCRYPTION_KEY` | Encryption key for two-factor authentication secrets |
| `MCP_API_KEY` | API key for the MCP management endpoint |

### Master Server (Optional)

Register your server with the daccord master server so users can discover it in the public server list.

| Variable | Default | Description |
|----------|---------|-------------|
| `MASTER_SERVER_PUBLIC_URL` | *(none)* | Your server's public URL (required to enable) |
| `MASTER_SERVER_URL` | `https://master.daccord.gg` | Master server endpoint |
| `MASTER_SERVER_NAME` | `Accord Server` | Display name in the server list |
| `MASTER_HEARTBEAT_INTERVAL` | `60` | Heartbeat interval in seconds |

## Building from Source

If you prefer not to use Docker:

```bash
git clone https://github.com/DaccordProject/accordserver.git
cd accordserver
cargo build --release
./target/release/accordserver
```

The server creates its SQLite database and data directory automatically on first run.

## Ports

Make sure the following ports are accessible:

| Port | Service |
|------|---------|
| 443, 80 | Caddy reverse proxy (HTTPS for chat and `wss://` LiveKit signaling) |
| 7881/TCP | LiveKit media over TCP (ICE/TCP fallback) |
| 7882/UDP | LiveKit media over UDP |

Keep `39099` (accordserver) and `7880` (LiveKit signaling) off the public internet. Caddy reaches them over the internal Docker network, and the Compose file doesn't publish them.

## Connecting from daccord

Once your server is running, open daccord and click the **+** button in the sidebar to add a new server. Enter your server's address and create an account, or sign in with the [administrator account](#creating-your-administrator-account). Use the HTTPS domain served by the Caddy reverse proxy, for example `chat.example.com`. The client connects to accordserver's plain-HTTP port `39099` directly only from the same machine, e.g. `http://localhost:39099` when running from source (the Compose stack doesn't publish `39099`). Plain `http://` to a LAN or public IP, such as `http://192.168.1.50:39099`, is rejected with "Accord server URL must use HTTPS. HTTP is allowed only for loopback development." Reach the server through the reverse proxy instead.

## Updating

Pull the latest image and restart:

```bash
docker compose pull
docker compose up -d
```

Migrations run automatically on startup, so the database schema is always kept up to date.

Curated games require `EXPERIENCES_ENABLED=true` and `EXPERIENCE_TRUSTED_KEYS`
(operator-provisioned Ed25519 publication keys). Owners manage reviewed versions
through Arcade in space settings. Legacy plugin archives are
not executable or installable; see [the host contract](../experiences/architecture.md).
