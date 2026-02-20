.PHONY: test test-cov lint run-api run-bot clean

test:
	source .venv/bin/activate && pytest

test-cov:
	source .venv/bin/activate && pytest --cov --cov-report=term-missing

lint:
	source .venv/bin/activate && ruff check . || true
	source .venv/bin/activate && mypy core/ || true

run-api:
	source .venv/bin/activate && uvicorn api.main:app --reload

run-bot:
	source .venv/bin/activate && python discord_bot/bot.py

clean:
	find . -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true
	find . -name "*.pyc" -delete 2>/dev/null || true
