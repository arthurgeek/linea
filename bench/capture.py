#!/usr/bin/env python3
"""Capture an existing benchmark unchanged, with explicit artifact provenance."""
import argparse
import datetime
import hashlib
import json
import os
import pathlib
import platform
import subprocess
import sys
import time


def digest(path):
    result = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            result.update(block)
    return result.hexdigest()


def atomic_json(path, value):
    temporary = path.with_suffix(".json.tmp")
    with temporary.open("w") as target:
        json.dump(value, target, indent=2, sort_keys=True)
        target.write("\n")
        target.flush()
        os.fsync(target.fileno())
    temporary.replace(path)


def utc_now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat()


def strings(value, name, nonempty=False):
    if not isinstance(value, list) or not all(isinstance(x, str) and x for x in value):
        raise ValueError(name + " must be an array of nonempty strings")
    if nonempty and not value:
        raise ValueError(name + " must not be empty")
    return value


def capture(manifest_path, output, arguments):
    raw_manifest = manifest_path.read_bytes()
    manifest = json.loads(raw_manifest)
    if manifest.get("version") != 1:
        raise ValueError("manifest version must be 1")
    base = manifest_path.resolve().parent

    def path_of(value):
        if not isinstance(value, str) or not value:
            raise ValueError("artifact paths must be nonempty strings")
        return (base / value).resolve(strict=True)

    inputs = {}

    def artifact(value):
        path = path_of(value)
        if not path.is_file():
            raise ValueError("artifact is not a file: " + str(path))
        inputs[str(path)] = digest(path)
        return str(path)

    paths = {key: artifact(manifest[key]) for key in ("executable", "compiler", "runtime")}
    sources = strings(manifest["sources"], "sources", nonempty=True)
    shaders = strings(manifest["shaders"], "shaders")
    paths["sources"] = [artifact(name) for name in sources]
    paths["shaders"] = [artifact(name) for name in shaders]
    strings(manifest["build_argv"], "build_argv", nonempty=True)
    cwd = path_of(manifest["cwd"])
    if not cwd.is_dir():
        raise ValueError("cwd must name a directory")
    for key in ("machine", "device"):
        if not isinstance(manifest[key], dict) or not manifest[key]:
            raise ValueError(key + " must supply explicit facts")
    device = manifest["device"]
    if device.get("kind") not in ("cpu", "gpu") or not device.get("description"):
        raise ValueError("device requires kind cpu/gpu and description")
    if device["kind"] == "gpu":
        if not device.get("driver") or not shaders:
            raise ValueError("GPU capture requires driver facts and retained shaders")
        paths["icd"] = artifact(device["icd"])
    if not isinstance(manifest["conditions"], str) or not manifest["conditions"]:
        raise ValueError("conditions must describe the measurement conditions")
    # All discovery and version probes precede the measured child. These are
    # explicit executable paths and argument vectors, never shell commands.
    tools = manifest["tools"]
    if not isinstance(tools, list) or not tools:
        raise ValueError("tools must identify the actual build tools")
    versions = []
    for tool in tools:
        executable = artifact(tool["path"])
        argv = [executable] + strings(tool["version_argv"], "version_argv", nonempty=True)
        version = subprocess.run(argv, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                 cwd=cwd, check=False)
        if version.returncode:
            raise ValueError("tool version probe failed: " + executable)
        versions.append({"argv": argv, "stdout": version.stdout.decode("utf-8", "replace"),
                         "stderr": version.stderr.decode("utf-8", "replace")})
    inputs[str(pathlib.Path(__file__).resolve())] = digest(pathlib.Path(__file__).resolve())
    git = {}
    for key, argv in (("head", ["git", "rev-parse", "HEAD"]),
                      ("tree", ["git", "rev-parse", "HEAD^{tree}"]),
                      ("status", ["git", "status", "--porcelain=v1", "--untracked-files=all"])):
        probe = subprocess.run(argv, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        git[key] = {"exit": probe.returncode, "stdout": probe.stdout.decode("utf-8", "replace")}
    output.mkdir(parents=True, exist_ok=False)
    (output / "manifest.json").write_bytes(raw_manifest)
    record = {"version": 1, "state": "running", "manifest": manifest,
              "manifest_sha256": hashlib.sha256(raw_manifest).hexdigest(),
              "resolved_paths": paths, "inputs_before": inputs,
              "argv": [paths["executable"]] + arguments, "cwd": str(cwd),
              "tools": versions, "git": git, "host": platform.uname()._asdict(),
              "environment": {key: os.environ[key] for key in
                  ("LINEA_RUNTIME", "VK_DRIVER_FILES", "VK_ICD_FILENAMES", "SDKROOT",
                   "CC", "CXX", "AR", "CFLAGS", "CXXFLAGS", "LDFLAGS") if key in os.environ}}
    atomic_json(output / "provenance.json", record)
    # Nothing is inserted into the benchmark's own timed boundaries. File I/O
    # here receives exactly the stdout/stderr the unmodified executable emits.
    record["started_utc"] = utc_now()
    start = time.monotonic_ns()
    with (output / "stdout").open("wb") as stdout, (output / "stderr").open("wb") as stderr:
        try:
            child = subprocess.run(record["argv"], cwd=cwd, stdout=stdout, stderr=stderr)
            child_exit = child.returncode
        except OSError as error:
            child_exit = 127
            record["launch_error"] = str(error)
    record["elapsed_ns"] = time.monotonic_ns() - start
    record["finished_utc"] = utc_now()
    record["child_exit"] = child_exit
    after = {}
    for path in inputs:
        try:
            after[path] = digest(pathlib.Path(path))
        except OSError:
            after[path] = None
    record["inputs_after"] = after
    record["changed_inputs"] = [path for path in inputs if after[path] != inputs[path]]
    record["inputs_unchanged"] = not record["changed_inputs"]
    record["outputs"] = {name: {"path": name, "bytes": (output / name).stat().st_size,
                                "sha256": digest(output / name)} for name in ("stdout", "stderr")}
    record["state"] = "complete"
    atomic_json(output / "provenance.json", record)
    if child_exit:
        return child_exit if child_exit > 0 else 128 - child_exit
    return 0 if record["inputs_unchanged"] else 2


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", required=True, type=pathlib.Path)
    parser.add_argument("--output", required=True, type=pathlib.Path)
    parser.add_argument("arguments", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    arguments = args.arguments
    if arguments[:1] == ["--"]:
        arguments = arguments[1:]
    try:
        return capture(args.manifest, args.output, arguments)
    except (OSError, ValueError, KeyError, TypeError) as error:
        print("benchmark capture: " + str(error), file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
