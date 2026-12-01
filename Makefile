.DEFAULT_GOAL := up
COMPOSE := docker compose

.PHONY: setup up run upgrade down restart ps logs build pull

setup:
	@if [ -e .env ] || [ -L .env ]; then printf '%s\n' '.env already exists.'; else \
		docker run --rm -it --user "$$(id -u):$$(id -g)" \
			--mount "type=bind,source=$(CURDIR),target=/app" --workdir /app \
			-e APP_ORIGIN=https://quota.chillix.me \
			node:24.16-bookworm-slim node scripts/setup.mjs; \
	fi

up: setup
	$(COMPOSE) up --build --wait --wait-timeout 90 quota-pilot

run upgrade: up

down:
	$(COMPOSE) down

restart:
	$(COMPOSE) restart

ps:
	$(COMPOSE) ps

logs:
	$(COMPOSE) logs -f

build:
	$(COMPOSE) build

pull:
	git pull --ff-only
	$(MAKE) upgrade
