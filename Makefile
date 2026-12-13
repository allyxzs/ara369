.PHONY: build test demo grafico serve clean

build:
	chmod +x bin/ara369
	./bin/ara369 --version

test: build
	./bin/ara369 test
	sh tests/testes.sh

demo: build
	./bin/ara369 demo

grafico: build
	./bin/ara369 grafico > assets/grafico.svg

serve: build
	./bin/ara369 serve

clean:
	rm -rf build
