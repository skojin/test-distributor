.PHONY: test

test:
	TMP=$$(mktemp -d) && KEMAL_ENV=test TD_PROJECTS=testapp:testkey TD_DATA_DIR=$$TMP crystal spec; rm -rf $$TMP

run: build
	TD_PROJECTS=distributor:secret123 TD_EDIT_ENABLED=1 ./bin/test-distributor

build:
	mkdir -p bin
	crystal build src/tests_distributor.cr -o bin/test-distributor

dev:
	find src/ | entr -r make run

clean:
	rm -rf bin data

# Docker
docker-build:
	docker-compose -f docker-compose-dev.yml build

docker-run:
	docker-compose -f docker-compose-dev.yml up --build test-distributor

docker-stop:
	docker-compose -f docker-compose-dev.yml down

docker-test:
	docker-compose -f docker-compose-dev.yml run --rm --build test crystal spec
