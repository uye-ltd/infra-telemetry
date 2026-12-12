.PHONY: init up down build logs status test test-config test-stack lint

COMPOSE = docker compose -f docker/docker-compose.yml
SERVICE ?= alloy-node

# docker/.env with this host's docker and systemd-journal GIDs; kept if it already exists.
init:
	./scripts/init-env.sh

# Needs infra-observability running locally: alloy-gateway joins its observability-ingest network.
up: init
	$(COMPOSE) up -d --wait

down:
	$(COMPOSE) down

# Local development only. On the server the infra-ansible executor deploys signed GHCR images; a local build
# would be unsigned yet carry the same tag, defeating the signature check.
build:
	$(COMPOSE) build --pull

logs:
	$(COMPOSE) logs -f $(SERVICE)

status:
	$(COMPOSE) ps

test: test-config lint test-stack

test-config:
	tests/config.sh
	tests/validate-configs.sh
	tests/promote-images.sh

lint:
	tests/lint.sh

test-stack:
	tests/stack.sh
