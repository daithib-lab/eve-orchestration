PLATFORM_DIR      := $(HOME)/projects/eve/platform
TRADER_DIR        := $(HOME)/projects/eve/trader
PROD_PLATFORM_DIR := /opt/eve/platform
PROD_TRADER_DIR   := /opt/eve/trader
PROD_LEDGER_DIR   := /opt/eve/ledger
PROD_UI_DIR       := /opt/eve/ui
PROD_BACKUP_DIR   := /opt/eve/backups
PROD_URL          := http://localhost:8090

PROD_COMPOSE := docker compose \
	-f $(PROD_PLATFORM_DIR)/docker-compose.yml \
	-f $(PROD_PLATFORM_DIR)/docker-compose.prod.yml \
	--env-file $(PROD_PLATFORM_DIR)/.env.prod

.PHONY: dev-up dev-down dev-logs dev-ps prod-deploy

dev-up:
	@echo "Creating dev postgres volume if not present..."
	docker volume create eve-platform-dev-postgres-data || true
	@echo "Building eve-platform app image..."
	docker compose -f $(PLATFORM_DIR)/docker-compose.yml \
	               -f $(PLATFORM_DIR)/docker-compose.dev.yml \
	               --env-file $(PLATFORM_DIR)/.env.dev \
	               -p eve-platform-dev build app
	@echo "Building eve-trader app image..."
	docker compose -f $(TRADER_DIR)/docker-compose.yml \
	               -f $(TRADER_DIR)/docker-compose.dev.yml \
	               --env-file $(PLATFORM_DIR)/.env.dev \
	               -p eve-trader-dev build app
	@echo "Building eve-ledger app image..."
	docker compose -f $(PLATFORM_DIR)/docker-compose.yml \
	               -f $(PLATFORM_DIR)/docker-compose.dev.yml \
	               --env-file $(PLATFORM_DIR)/.env.dev \
	               -p eve-platform-dev build eve-ledger-app
	@# nginx.conf is copied into the nginx image, so it needs a rebuild too.
	@echo "Building nginx and eve-ui images..."
	docker compose -f $(PLATFORM_DIR)/docker-compose.yml \
	               -f $(PLATFORM_DIR)/docker-compose.dev.yml \
	               --env-file $(PLATFORM_DIR)/.env.dev \
	               -p eve-platform-dev build nginx eve-ui
	@echo "Starting eve-platform stack (postgres, nginx, ui, platform app, trader app, ledger app)..."
	docker compose -f $(PLATFORM_DIR)/docker-compose.yml \
	               -f $(PLATFORM_DIR)/docker-compose.dev.yml \
	               --env-file $(PLATFORM_DIR)/.env.dev \
	               -p eve-platform-dev up -d
	@echo "Dev environment up. nginx on port 8091."

dev-down:
	docker compose -p eve-platform-dev down

dev-logs:
	docker compose -f $(PLATFORM_DIR)/docker-compose.yml \
	               -f $(PLATFORM_DIR)/docker-compose.dev.yml \
	               -p eve-platform-dev logs -f

dev-ps:
	docker compose -p eve-platform-dev ps

prod-deploy:
	@echo "==================================================================="
	@echo "  PROD DEPLOY — $(shell date)"
	@echo "==================================================================="
	@echo ""
	@echo "--- [1/8] Pulling latest code ---"
	sudo git -C $(PROD_PLATFORM_DIR) fetch origin
	sudo git -C $(PROD_PLATFORM_DIR) reset --hard origin/main
	sudo git -C $(PROD_TRADER_DIR) fetch origin
	sudo git -C $(PROD_TRADER_DIR) reset --hard origin/main
	@# eve-ledger's default branch is master, not main.
	sudo git -C $(PROD_LEDGER_DIR) fetch origin
	sudo git -C $(PROD_LEDGER_DIR) reset --hard origin/master
	sudo git -C $(PROD_UI_DIR) fetch origin
	sudo git -C $(PROD_UI_DIR) reset --hard origin/main
	@echo ""
	@echo "--- [2/8] Backing up database ---"
	@# pipefail: without it a failed pg_dump still exits 0 through tee, and the
	@# deploy would carry on to the migrations with an empty backup.
	@bash -c 'set -euo pipefail; \
		f=$(PROD_BACKUP_DIR)/eve_trader_$$(date +%Y%m%d_%H%M%S).sql; \
		sudo docker exec eve-platform-prod-postgres pg_dump -U eve_trader eve_trader \
			| sudo tee "$$f" > /dev/null; \
		echo "Backup written to $$f"'
	@echo ""
	@echo "--- [3/8] Applying eve-platform migrations ---"
	@bash -c 'for f in $$(ls $(PROD_PLATFORM_DIR)/eve_platform/db/migrations/*.sql | sort); do echo "  Applying $$f..."; sudo docker exec -i eve-platform-prod-postgres psql -U eve_trader -d eve_trader < "$$f"; done'
	@echo ""
	@echo "--- [4/8] Applying eve-trader migrations ---"
	@bash -c 'for f in $$(ls $(PROD_TRADER_DIR)/eve_trader/db/migrations/*.sql | sort); do echo "  Applying $$f..."; sudo docker exec -i eve-platform-prod-postgres psql -U eve_trader -d eve_trader < "$$f"; done'
	@echo ""
	@echo "--- [5/8] Building eve-trader app image ---"
	@# eve-trader-app has no build: block in platform's compose files (it's a
	@# static `image: eve-trader-prod-app` reference there) — `up -d --build`
	@# against platform's compose alone never rebuilds it. Build it explicitly
	@# from trader's own compose file, same as dev-up does, tagging the image
	@# `eve-trader-prod-app` so platform's compose picks it up in step 6.
	sudo docker compose -f $(PROD_TRADER_DIR)/docker-compose.yml \
	               --env-file $(PROD_PLATFORM_DIR)/.env.prod \
	               -p eve-trader-prod build app
	@echo ""
	@echo "--- [6/8] Building eve-ledger app image and applying its migrations ---"
	@# Ledger uses its own runner, which records applied files in
	@# schema_migrations. Do not replay its files in a loop like the two above:
	@# 010 is not idempotent. The new image carries the new migrations, so build
	@# first, and migrate before step 7 puts code that needs them into service.
	$(PROD_COMPOSE) build eve-ledger-app
	$(PROD_COMPOSE) run --rm --no-deps -T eve-ledger-app python -m eve_ledger.db.migrate
	@echo ""
	@echo "--- [7/8] Restarting prod stack (rebuilds stale images) ---"
	$(PROD_COMPOSE) up -d --build
	@echo ""
	@echo "Waiting 15 seconds for stack to stabilise..."
	sleep 15
	@echo "--- [8/8] Health check ---"
	@failed=0; \
	for path in / /health /platform/health /ledger/health; do \
		if curl -sf --max-time 10 --retry 6 --retry-delay 5 --retry-all-errors \
			-o /dev/null $(PROD_URL)$$path; then \
			echo "  OK    $$path"; \
		else \
			echo "  FAIL  $$path"; failed=1; \
		fi; \
	done; \
	echo ""; \
	if [ $$failed -eq 0 ]; then \
		echo "SUCCESS: prod deploy complete."; \
	else \
		echo "FAILURE: health check failed. Inspect with: docker compose -p eve-platform-prod logs"; \
		exit 1; \
	fi
