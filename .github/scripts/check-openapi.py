"""Check the exporter fixture using readers independent of Linea."""

import json
import sys
from pathlib import Path

import yaml
from jsonschema import Draft202012Validator
from openapi_spec_validator import validate


def model(document, reference):
    prefix = "#/components/schemas/"
    assert reference["$ref"].startswith(prefix)
    name = reference["$ref"].removeprefix(prefix)
    schema = document["components"]["schemas"][name]
    Draft202012Validator.check_schema(schema)
    return Draft202012Validator(schema)


def check(document):
    validate(document)
    item = document["paths"]["/items/{id}"]
    update = item["patch"]
    assert update["summary"] == "Update\u007f\u0085\u2028\u2029\ufffe\uffff\n📦"
    assert update["security"] == [{"bearerAuth": []}]
    assert document["components"]["securitySchemes"]["bearerAuth"]["scheme"] == "bearer"
    responses = update["responses"]
    assert "Location" in responses["200"]["headers"]
    assert "content" not in item["delete"]["responses"]["204"]
    failure = responses["409"]["content"]["application/vnd.linea.domain-error+json"]["schema"]
    assert len(failure["oneOf"]) == 2
    request = update["requestBody"]["content"]["application/json"]["schema"]
    response = responses["200"]["content"]["application/json"]["schema"]
    for schema in (request, response):
        product = model(document, schema)
        product.validate({"quantity": 1, "discount": 2})
        product.validate({"quantity": 1, "discount": None})
        assert not product.is_valid({"quantity": -1})
        assert not product.is_valid({"quantity": 1, "discount": "invalid"})
        assert not product.is_valid({"discount": 2})
    model(document, request).validate({"quantity": 1})
    assert not model(document, response).is_valid({"quantity": 1})


if __name__ == "__main__":
    spec = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
    assert spec == yaml.safe_load(Path(sys.argv[2]).read_text(encoding="utf-8"))
    check(spec)
