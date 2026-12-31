"""Bind a local compiler to the actual inputs used by linea-update."""

import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[2]
INPUTS = ("build.zig", "build.zig.zon", "build", "src", "runtime",
          "docs/linea-semantics.md", "tests/fuzz/corpus.zig", "flake.nix", "flake.lock")


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def inputs():
    listing = git("ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *INPUTS)
    paths = set(listing.split(b"\0")) - {b""}
    # Match the compiler's embedded library walk, even for ignored data.
    for directory, _, files in os.walk(ROOT / "std"):
        for name in files:
            path = Path(directory) / name
            if not name.endswith(".md") and path.is_file() and not path.is_symlink():
                paths.add(os.fsencode(path.relative_to(ROOT)))
    # The compiler imports individual test fixtures, not the entire corpus.
    paths.update(re.findall(rb'"(tests/[^"]+\.lin)"', (ROOT / "build.zig").read_bytes()))
    digest = hashlib.sha256()
    for name in sorted(paths):
        path = ROOT / os.fsdecode(name)
        digest.update(name + b"\0")
        if path.is_symlink():
            digest.update(b"L" + hashlib.sha256(os.fsencode(os.readlink(path))).digest())
        elif path.is_file():
            digest.update(b"F" + hashlib.sha256(path.read_bytes()).digest())
        else:
            digest.update(b"-")
    return {
        "revision": git("rev-parse", "--verify", "HEAD").decode().strip(),
        "checkout": hashlib.sha256(os.fsencode(ROOT)).hexdigest(),
        "source_sha256": digest.hexdigest(),
    }


def expected(gpu):
    arch = {"arm64": "aarch64", "AMD64": "x86_64"}.get(platform.machine(), platform.machine())
    return dict(inputs(), optimize="ReleaseFast", gpu=gpu, tracy=False, arch=arch,
                os={"Darwin": "macos", "Linux": "linux"}[platform.system()],
                runtime_abi=1, numerics="accelerated")


def runtimes(compiler):
    archives = {}
    for name in ("liblinea_rt.a", "liblinea_rt_checked.a"):
        path = compiler.parent.parent / "lib" / name
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"missing regular runtime archive {name}")
        archives[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return archives


def target_plan_digest(compiler):
    installed = compiler.with_name("linea-target-plan")
    selected = shutil.which("linea-target-plan")
    if installed.is_symlink() or not installed.is_file() or not selected:
        raise ValueError("missing regular target planner")
    digest = hashlib.sha256(installed.read_bytes()).hexdigest()
    if hashlib.sha256(Path(selected).read_bytes()).hexdigest() != digest:
        raise ValueError("target planner on PATH differs from the installed build")
    return digest


def verify(path, required):
    if path.is_symlink() or not path.is_file() or not os.access(path, os.X_OK):
        raise ValueError("expected a regular compiler executable")
    required["executable_sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
    actual = json.loads(subprocess.check_output([path, "--build-info", "--json"]))
    for field, value in required.items():
        if actual.get(field) != value:
            raise ValueError(f"compiler {field} differs from this checkout or build")
    return dict(actual, runtime_sha256=runtimes(path), target_plan_sha256=target_plan_digest(path))


def install(compiler, gpu, build_args=()):
    required = expected(gpu == "true")
    subprocess.run(["zig", "build", "-Drelease", f"-Dgpu={gpu}",
                    f"-Dcompiler-revision={required['revision']}",
                    f"-Dcompiler-source={required['source_sha256']}",
                    f"-Dcompiler-checkout={required['checkout']}",
                    "--prefix", str(compiler.parent.parent), *build_args], cwd=ROOT, check=True)
    if inputs() != {key: required[key] for key in ("revision", "checkout", "source_sha256")}:
        raise ValueError("compiler inputs changed during the build")
    actual = verify(compiler, required)
    receipt = compiler.with_name("linea.build.json")
    temporary = receipt.with_suffix(f".{os.getpid()}.tmp")
    output = temporary.open("x")
    try:
        with output:
            json.dump(actual, output, sort_keys=True)
        temporary.replace(receipt)
    finally:
        temporary.unlink(missing_ok=True)
    return actual


def main():
    action, path, gpu = sys.argv[1:]
    if gpu not in ("true", "false"):
        raise ValueError("expected a development shell with a selected GPU configuration")
    if os.environ.get("LINEA_RUNTIME"):
        raise ValueError("LINEA_RUNTIME overrides the installed runtime")
    compiler = Path(path).absolute()
    receipt = compiler.with_name("linea.build.json")
    if action == "build":
        actual = install(compiler, gpu)
    elif action == "verify":
        # Check the installation before executing anything at the selected path.
        if compiler.is_symlink() or not compiler.is_file() or receipt.is_symlink():
            raise ValueError("expected a regular compiler and build receipt")
        recorded = json.loads(receipt.read_text())
        if recorded.get("executable_sha256") != hashlib.sha256(compiler.read_bytes()).hexdigest():
            raise ValueError("compiler digest differs from the installed build")
        actual = verify(compiler, expected(gpu == "true"))
        if actual != recorded:
            raise ValueError("compiler build information differs from the installation")
    else:
        raise ValueError("unknown compiler identity operation")
    print(json.dumps(actual, sort_keys=True))


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"linea: {error}. Run linea-update in this development shell.")
