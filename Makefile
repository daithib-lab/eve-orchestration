PLATFORM_DIR      := $(HOME)/projects/eve/platform
TRADER_DIR        := $(HOME)/projects/eve/trader
PROD_PLATFORM_DIR := /opt/eve/platform
PROD_TRADER_DIR   := /opt/eve/trader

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
	@echo "Starting eve-platform stack (postgres, nginx, platform app, trader app, ledger app)..."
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
	@echo "--- [1/7] Pulling latest code ---"
	sudo git -C $(PROD_PLATFORM_DIR) fetch origin
	sudo git -C $(PROD_PLATFORM_DIR) reset --hard origin/main
	sudo git -C $(PROD_TRADER_DIR) fetch origin
	sudo git -C $(PROD_TRADER_DIR) reset --hard origin/main
	@echo ""
	@echo "--- [2/7] Backing up database ---"
	sudo docker exec eve-platform-prod-postgres pg_dump -U eve_trader eve_trader \
		| sudo tee /opt/eve/backups/eve_trader_$$(date +%Y%m%d_%H%M%S).sql > /dev/null
	@echo "Backup written to /opt/eve/backups/"
	@echo ""
	@echo "--- [3/7] Applying eve-platform migrations ---"
	@bash -c 'for f in $$(ls $(PROD_PLATFORM_DIR)/eve_platform/db/migrations/*.sql | sort); do echo "  Applying $$f..."; sudo docker exec -i eve-platform-prod-postgres psql -U eve_trader -d eve_trader < "$$f"; done'
	@echo ""
	@echo "--- [4/7] Applying eve-trader migrations ---"
	@bash -c 'for f in $$(ls $(PROD_TRADER_DIR)/eve_trader/db/migrations/*.sql | sort); do echo "  Applying $$f..."; sudo docker exec -i eve-platform-prod-postgres psql -U eve_trader -d eve_trader < "$$f"; done'
	@echo ""
	@echo "--- [5/7] Building eve-trader app image ---"
	@# eve-trader-app has no build: block in platform's compose files (it's a
	@# static `image: eve-trader-prod-app` reference there) — `up -d --build`
	@# against platform's compose alone never rebuilds it. Build it explicitly
	@# from trader's own compose file, same as dev-up does, tagging the image
	@# `eve-trader-prod-app` so platform's compose picks it up in step 6.
	sudo docker compose -f $(PROD_TRADER_DIR)/docker-compose.yml \
	               --env-file $(PROD_PLATFORM_DIR)/.env.prod \
	               -p eve-trader-prod build app
	@echo ""
	@echo "--- [6/7] Restarting prod stack (rebuilds stale images) ---"
	docker compose \
	  -f /opt/eve/platform/docker-compose.yml \
	  -f /opt/eve/platform/docker-compose.prod.yml \
	  --env-file /opt/eve/platform/.env.prod \
	  up -d --build
	@echo ""
	@echo "Waiting 15 seconds for stack to stabilise..."
	sleep 15
	@echo "--- [7/7] Health check ---"
	@if curl -sf http://localhost:8090/health | python3 -m json.tool; then \
		echo ""; \
		echo "SUCCESS: prod deploy complete."; \
	else \
		echo ""; \
		echo "FAILURE: health check failed — check: make -C /opt/eve prod-logs"; \
		exit 1; \
	fi