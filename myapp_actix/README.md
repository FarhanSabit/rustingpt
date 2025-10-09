# MyApp Actix Dev

## Features
- Actix Web 4
- JWT Auth with RS256
- TOTP 2FA
- Redis session store
- Postgres database with SQLx
- Rate-limiting middleware
- Structured logging (tracing)
- Docker Compose for dev
- CI workflow

## Run Dev Environment
```bash
cp .env.example .env
docker-compose -f docker/docker-compose.dev.yml up --build
```
Access the API at http://localhost:3000
