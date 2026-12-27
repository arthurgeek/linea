The export command links the contract without a server implementation.
It writes the same JSON to a file or to standard output, and refuses to
overwrite an existing destination.

  $ linea build "$LINEA_ROOT/tests/cmd/fixtures/openapi_export.lin" -o describe
  $ ./describe --title Catalog --version 1 > first.json
  $ ./describe --title Catalog --version 1 --output second.json
  $ cmp -s first.json second.json
  $ grep -Fq '"summary":"Inventory"' first.json
  $ ./describe --title Catalog --version 1 --yaml --output catalog.yaml
  $ grep -Fq '"summary": "Inventory"' catalog.yaml
  $ if ./describe --title Other --version 2 --output second.json 2>failure; then exit 1; fi
  $ cmp -s first.json second.json
