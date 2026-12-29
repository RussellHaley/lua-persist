"""Generate the release SDK and standalone host CycloneDX inventory."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
import json
import os
from pathlib import Path
import platform
import re
import subprocess
import uuid

ROOT = Path(__file__).resolve().parents[1]
VERSION = "0.7.0-beta.1"
ROCK_VERSION = "0.7.0beta1"
OUTPUT = Path(f"build/lua-persist-{VERSION}.cdx.json")
ROCK = Path(f"lua-persist-{ROCK_VERSION}-1.rockspec")
BUILD = Path("platform/host/build.sh")
HOST = Path("build/host")
# Explicit outputs of one host build. Ignore stale acceleration variants.
LINKS = ["lua", "sqlite3", "openssl", "zstd"]
MODULES = {
    "lp_native.so": LINKS + ["lz4"],
    "pool/lp_native.so": LINKS + ["lz4"],
    "pool-mbedtls/lp_native.so": LINKS + ["lz4", "mbedtls"],
    "lp_lmdb.so": ["lua", "lmdb"],
    "regression/lp_native.so": LINKS,
    "regression/lp_lmdb.so": ["lua", "lmdb"],
}
LICENSES = {
    "lua": "MIT", "openssl": "Apache-2.0", "zstd": "BSD-3-Clause OR GPL-2.0-only",
    "lmdb": "OLDAP-2.8", "lz4": "BSD-2-Clause", "mbedtls": "Apache-2.0 OR GPL-2.0-or-later",
}


def command(*args):
    return subprocess.check_output(args, text=True).strip()


def digest(path):
    return [{"alg": "SHA-256", "content": sha256(path.read_bytes()).hexdigest()}]


def prop(name, value):
    return {"name": "luapersist:" + name, "value": value}


def package(ref, name, version, license_id, scope="optional"):
    if not version:
        raise ValueError("missing version for " + name)
    if ref == "sqlite3":
        license_entry = {"license": {"name": "Public domain", "url": "https://sqlite.org/copyright.html"}}
    elif " OR " in license_id:
        license_entry = {"expression": license_id}
    else:
        license_entry = {"license": {"id": license_id}}
    return {"type": "library", "bom-ref": ref, "name": name, "version": version,
            "scope": scope, "purl": f"pkg:generic/{name}@{version}", "licenses": [license_entry]}


def pinned():
    pins = re.findall(r"^pin (\S+) (\S+) ([a-f0-9]{40})$", BUILD.read_text(), re.M)
    if len(pins) != 3 or {Path(p).name for p, _, _ in pins} != {"lmdb", "lz4", "mbedtls"}:
        raise ValueError("review new host build pins")
    for path, repo, rev in pins:
        git = ("git", "-C", path)
        if command(*git, "rev-parse", "HEAD") != rev or command(*git, "status", "--porcelain"):
            raise ValueError("unexpected source tree for " + repo)
        base = Path(path)
        ref = base.name
        if ref == "mbedtls":
            header = (base / "include/mbedtls/build_info.h").read_text()
            version = re.search(r'#define MBEDTLS_VERSION_STRING\s+"([\d.]+)"', header)[1]
        else:
            file, prefix, last = (("lib/lz4.h", "LZ4", "RELEASE") if ref == "lz4" else
                                  ("libraries/liblmdb/lmdb.h", "MDB", "PATCH"))
            header = (base / file).read_text()
            version = ".".join(re.search(rf"#define {prefix}_VERSION_{part}\s+(\d+)", header)[1]
                               for part in ("MAJOR", "MINOR", last))
        component = package(ref, ref, version, LICENSES[ref])
        component["externalReferences"] = [{"type": "vcs", "url": f"https://github.com/{repo}/tree/{rev}"}]
        component["properties"] = [prop("commit", rev), prop("linkage", "embedded source subset")]
        yield component


def sdk():
    # Evaluate only the declarative rockspec, with no Lua globals.
    lines = command("lua", "-E", "-e", f"""
        local r = {{}}
        assert(loadfile('{ROCK}', 't', r))()
        assert(r.version == '{ROCK_VERSION}-1' and r.source.tag == 'v{VERSION}')
        assert(#r.dependencies == 1 and r.dependencies[1] == 'lua >= 5.4')
        print(r.package, r.description.license, r.source.url)
        for _, path in pairs(r.build.modules) do print(path) end
    """).splitlines()
    name, license_id, source = lines[0].split()
    files = sorted(lines[1:])
    if not files or len(set(files)) != len(files) or any(
            not re.fullmatch(r"persist/[\w/]+\.lua", file) for file in files):
        raise ValueError("review rockspec module inventory")
    root = package("sdk", name, VERSION, license_id, "required")
    root["externalReferences"] = [{"type": "vcs", "url": source.removeprefix("git+")}]
    root["components"] = [{"type": "file", "name": file, "bom-ref": "file:" + file,
                           "hashes": digest(Path(file))} for file in [str(ROCK), *files]]
    root["description"] = "Portable SDK code from the release rockspec. Requires Lua >= 5.4."
    return root


def host_links(path, inputs):
    # Linux linkers may drop unused arguments. Keep build inputs separate
    # from observed dependencies on systems without a Mach-O reader.
    if platform.system() != "Darwin":
        return inputs, [prop("link-evidence", "declared host build inputs")]
    aliases = {"libssl": "openssl", "libcrypto": "openssl",
               "libzstd": "zstd", "libsqlite3": "sqlite3"}
    libraries = []
    for line in command("otool", "-L", HOST / path).splitlines()[1:]:
        lib = Path(line.strip().split(" (compatibility version")[0])
        if str(lib).startswith(("/usr/lib/", "/System/Library/")):
            continue
        name = lib.name.split(".")[0]
        if name not in aliases or aliases[name] not in inputs:
            raise ValueError(f"review host dependency {lib.name} in {path}")
        ref = aliases[name]
        pc = "libzstd" if ref == "zstd" else ref
        directory = Path(command("pkg-config", "--variable=libdir", pc))
        if lib.is_absolute() and not lib.samefile(directory / lib.name):
            raise ValueError(f"pkg-config library mismatch for {lib.name}")
        libraries.append(lib.name)
    keep = {aliases[name.split(".")[0]] for name in libraries}
    deps = [ref for ref in inputs if ref not in aliases.values() or ref in keep]
    return deps, [prop("link-evidence", "otool -L")] + [prop("linked", name) for name in libraries]


def inventory():
    portable = sdk()
    root = {"type": "library", "name": "lua-persist-host", "version": VERSION,
            "bom-ref": "build", "description": (
                "SDK code and standalone host build. Optional modules are alternative builds. "
                "Excludes OS libraries, toolchains, workload programs, documentation and firmware."),
            "properties": [
                prop("base-commit", command("git", "rev-parse", "HEAD")),
                prop("working-tree", "modified" if command("git", "status", "--porcelain") else "clean"),
                prop("host", platform.system() + "-" + platform.machine()),
                prop("build-script-sha256", digest(BUILD)[0]["content"]),
            ]}
    components = [portable]
    for ref in LINKS:
        pc = "libzstd" if ref == "zstd" else ref
        version = command("pkg-config", "--modversion", pc)
        item = package(ref, ref, version, LICENSES.get(ref), "required" if ref == "lua" else "optional")
        item["properties"] = [prop("pkg-config", pc)]
        components.append(item)
    components.extend(pinned())
    edges = {"build": ["sdk"] + list(MODULES), "sdk": ["lua"]}
    for path, inputs in MODULES.items():
        name = "lua-persist-" + path.removesuffix(".so").replace("/", "-").replace("_", "-")
        item = package(path, name, VERSION, portable["licenses"][0]["license"]["id"])
        item["hashes"] = digest(HOST / path)
        edges[path], evidence = host_links(path, inputs)
        item["properties"] = [prop("host-module", path), *evidence]
        if path.startswith("regression/"):
            item["description"] = "Regression fixture only"
        elif path == "lp_lmdb.so":
            item["description"] = "Host workload variant with an enlarged LMDB map"
        elif path.startswith("pool"):
            item["description"] = "RAM32 host fixture"
        if "mbedtls" in inputs:
            arm = HOST / "pool-mbedtls-arm/lp_native.so"
            accelerated = arm.exists() and digest(arm) == item["hashes"]
            item["properties"].append(prop("mbedtls-aes", "ARM" if accelerated else "software"))
        components.append(item)
    file_ids = [file["bom-ref"] for file in portable["components"]]
    ids = ["build"] + [c["bom-ref"] for c in components] + file_ids
    referenced = {ref for deps in edges.values() for ref in deps}
    if len(set(ids)) != len(ids) or set(ids) != {"build", *referenced, *file_ids}:
        raise ValueError("duplicate or unconnected component")
    return {"$schema": "http://cyclonedx.org/schema/bom-1.6.schema.json",
            "bomFormat": "CycloneDX", "specVersion": "1.6", "version": 1,
            "metadata": {"component": root, "lifecycles": [{"phase": "build"}]},
            "components": components,
            "dependencies": [{"ref": ref, "dependsOn": edges.get(ref, [])} for ref in ids],
            "compositions": [{"aggregate": "incomplete", "assemblies": ["build"]}]}


def validate(doc, directory):
    from jsonschema import Draft7Validator
    from referencing import Registry, Resource
    schemas = [json.loads((directory / file).read_text()) for file in
               ("bom-1.6.schema.json", "spdx.schema.json", "jsf-0.82.schema.json")]
    registry = Registry().with_resources((s["$id"], Resource.from_contents(s)) for s in schemas)
    Draft7Validator(schemas[0], registry=registry, format_checker=Draft7Validator.FORMAT_CHECKER).validate(doc)
    print("PASS CycloneDX 1.6 schema")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="compare existing inventory with current build")
    parser.add_argument("--schema-dir", type=Path, help="validate with local CycloneDX 1.6 schemas")
    args = parser.parse_args()
    os.chdir(ROOT)
    doc = inventory()
    if args.check:
        existing = json.loads(OUTPUT.read_text())
        doc["serialNumber"] = existing["serialNumber"]
        doc["metadata"]["timestamp"] = existing["metadata"]["timestamp"]
        if doc != existing:
            raise ValueError("SBOM differs from current inputs, run make sbom")
    else:
        doc["serialNumber"] = uuid.uuid4().urn
        doc["metadata"]["timestamp"] = datetime.now(timezone.utc).isoformat(timespec="seconds")
    if args.schema_dir:
        validate(doc, args.schema_dir)
    if not args.check:
        OUTPUT.write_text(json.dumps(doc, indent=2) + "\n")
    print(f"PASS {OUTPUT} ({len(doc['components'])} libraries, "
          f"{len(doc['components'][0]['components'])} SDK files)")


if __name__ == "__main__":
    main()
