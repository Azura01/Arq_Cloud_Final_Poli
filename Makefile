# Atajos locales: reproducen exactamente lo que hace el pipeline.
.PHONY: install lint test sast sca build build-verify tf-fmt tf-validate tf-test checkov policy-test ci

PY ?= python3
TF ?= terraform

install:
	$(PY) -m pip install -r app/requirements-dev.txt checkov

lint:
	cd app && ruff check src tests && ruff format --check src tests

test:
	cd app && pytest

sast:
	cd app && bandit -r src -c pyproject.toml

sca:
	pip-audit --require-hashes --disable-pip -r app/requirements.lock

build:
	scripts/build.sh dist/orders-api.zip

build-verify: build
	scripts/build.sh /tmp/rebuild.zip
	@test "$$(cut -d' ' -f1 dist/orders-api.zip.sha256)" = "$$(cut -d' ' -f1 /tmp/rebuild.zip.sha256)" \
	  && echo "Build reproducible: hashes idénticos"

tf-fmt:
	$(TF) fmt -check -recursive infra

tf-validate:
	for d in infra infra/bootstrap; do $(TF) -chdir=$$d init -backend=false -input=false >/dev/null && $(TF) -chdir=$$d validate; done

tf-test: build
	$(TF) -chdir=infra test

checkov:
	checkov -d infra --config-file .checkov.yaml

policy-test:
	conftest verify -p policies

ci: lint sast test sca build-verify tf-fmt tf-validate tf-test checkov policy-test
