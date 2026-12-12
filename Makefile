.PHONY: help install_bump2version local-start start end clear logs lock quality tests bump_major bump_minor bump_patch

help:
	@echo "Alvos disponíveis:"
	@echo "  make local-start  roda o servidor de navegador localmente (porta 5555)"
	@echo "  make start        sobe o Hermes (docker compose up -d)"
	@echo "  make end          para o contêiner do Hermes"
	@echo "  make clear        remove o contêiner do Hermes (docker compose down)"
	@echo "  make logs         acompanha os logs do Hermes"
	@echo "  make lock         gera/atualiza o poetry.lock"
	@echo "  make quality      instala o pre-commit e roda ruff/format em todos os arquivos"
	@echo "  make tests        roda o pytest com cobertura (mínimo 70%)"
	@echo "  make bump_patch   ex.: 1.0.2 -> 1.0.3"
	@echo "  make bump_minor   ex.: 1.0.2 -> 1.1.0"
	@echo "  make bump_major   ex.: 1.0.2 -> 2.0.0"

install_bump2version:
	@python3 -m pip install -q bump2version

# Target to run the browser server (FastAPI + Playwright) on this machine
local-start:
	@echo "Starting the browser server locally..."
	@python3 -m pip install -q poetry==1.8.3
	@poetry install --only main
	@poetry run playwright install chromium
	@poetry run python browser/browser_server.py

# Target to start the Hermes service (needs .env, see ./install.sh)
start:
	@echo "Starting Hermes..."
	@docker compose up -d

# Target to stop the Hermes service
end:
	@echo "Stopping Hermes..."
	@docker compose stop hermes

# Target to remove the Hermes container (memories in ~/.hermes are kept)
clear:
	@echo "Removing the Hermes container..."
	@docker compose down

# Target to follow the Hermes logs
logs:
	@docker compose logs -f hermes

# Target to invoke the poetry lock process
lock:
	@echo "Starting the lock process..."
	@python3 -m pip install -q poetry==1.8.3
	@poetry lock

# Target to invoke the quality process
quality:
	@echo "Starting the quality process..."
	@python3 -m pip install -q pre-commit==3.8.0
	@pre-commit install
	@pre-commit run --all-files

# Target to invoke the testing process
tests:
	@echo "Starting the tests process..."
	@poetry install --with dev
	@poetry run pytest --cov=. --cov-fail-under=70

# Bump major version
bump_major: install_bump2version
	@echo "Bumping major version..."
	@bump2version major

# Bump minor version
bump_minor: install_bump2version
	@echo "Bumping minor version..."
	@bump2version minor

# Bump patch version
bump_patch: install_bump2version
	@echo "Bumping patch version..."
	@bump2version patch
