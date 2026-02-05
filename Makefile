.PHONY: build run clean docker-build docker-run docker-stop

# Local development
build:
	mkdir -p bin
	crystal build src/kamal_distributor.cr -o bin/server

run: build
	mkdir -p data
	./bin/server

clean:
	rm -rf bin data

# Docker
docker-build:
	docker-compose build

docker-run:
	docker-compose up

docker-stop:
	docker-compose down
