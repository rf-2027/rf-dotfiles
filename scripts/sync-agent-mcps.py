#!/usr/bin/env python3
"""Unified MCP synchronization engine for rf-dotfiles.

Reads a single declarative catalog (.chezmoidata/mcp-servers.json) and
idempotently converges MCP server entries across configured AI clients
(AGY/Gemini, Grok, Cursor, OpenCode, zaly, and future clients such as Codex).

Design invariants:
- Single Source of Truth: adding a new server or client happens in the
  manifest (plus a small dialect renderer only if a client uses a brand-new
  config shape).
- Transactional validation: every targeted client config is parsed and
  validated BEFORE any file is written. Invalid JSON/TOML or conflicting
  structure aborts with exit code 1 and leaves all files untouched.
- Idempotent & non-destructive: unrelated keys, servers, comments, and
  file permissions are preserved. If managed entries already match, the
  target file is not rewritten (inode unchanged).
- Secret safety: bearer tokens read from local files (e.g.
  ~/.config/honcho/api-key) are never printed to stdout/stderr, and any
  JSON config file that embeds an Authorization header is forced to 0600.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tomllib
from pathlib import Path
from typing import Any


BARE_TOML_KEY_RE = re.compile(r"^[A-Za-z0-9_-]+$")


class SyncError(Exception):
    """Raised when a manifest or target client config is invalid."""


def fail(message: str) -> None:
    raise SyncError(message)


def entry_applies_to_user(
    spec: dict[str, Any],
    user: str,
    groups: dict[str, list[str]],
) -> bool:
    if spec.get("scope") == "all":
        return True
    group_name = spec.get("group")
    if isinstance(group_name, str):
        if group_name not in groups:
            fail(f"grupo desconocido en el manifiesto: {group_name!r}")
        if user in groups[group_name]:
            return True
    users = spec.get("users")
    if isinstance(users, list):
        return user in users
    return False


def harden_secret_dirs(
    home: Path,
    user: str,
    groups: dict[str, list[str]],
    secret_dirs: list[dict[str, Any]],
) -> None:
    for item in secret_dirs:
        if not entry_applies_to_user(item, user, groups):
            continue
        dir_path = home / item["dir"]
        dir_path.mkdir(parents=True, exist_ok=True)
        dir_path.chmod(0o700)
        for rel_file in item.get("files", []):
            file_path = dir_path / rel_file
            if file_path.is_file():
                file_path.chmod(0o600)


def read_secret_token(home: Path, rel_path: str | None) -> str:
    if not rel_path:
        return ""
    token_path = home / rel_path
    if not token_path.is_file():
        return ""
    try:
        token = token_path.read_text(encoding="utf-8").strip()
    except OSError as exc:
        fail(f"no se puede leer el archivo de clave {token_path}: {exc}")
    # Remove any internal whitespace/newlines from pasted tokens.
    return "".join(token.split())


def merged_headers(spec: dict[str, Any], client_name: str, bearer_token: str) -> dict[str, str]:
    headers: dict[str, str] = {}
    client_specific = spec.get("client_headers", {}).get(client_name, {})
    if isinstance(client_specific, dict):
        headers.update(client_specific)
    base_headers = spec.get("headers", {})
    if isinstance(base_headers, dict):
        headers.update(base_headers)
    if bearer_token:
        headers["Authorization"] = f"Bearer {bearer_token}"
    return headers


def build_client_entry(
    dialect: str,
    client_name: str,
    spec: dict[str, Any],
    home: Path,
) -> tuple[dict[str, Any], bool]:
    """Return (entry_dict, contains_embedded_secret) for the given client dialect."""
    transport = spec.get("transport")
    if transport not in ("stdio", "http"):
        fail(f"transporte no soportado: {transport!r}")

    rel_token = spec.get("bearer_token_file")

    if dialect == "agy":
        if transport == "stdio":
            entry: dict[str, Any] = {
                "command": spec["command"],
                "args": list(spec.get("args", [])),
            }
            if spec.get("env"):
                entry["env"] = dict(spec["env"])
            entry["disabled"] = False
            return entry, False

        token = read_secret_token(home, rel_token)
        headers = merged_headers(spec, client_name, token)
        entry = {"url": spec["url"]}
        if headers:
            entry["headers"] = headers
        entry["disabled"] = False
        return entry, bool(token)

    if dialect == "cursor":
        if transport == "stdio":
            entry = {
                "command": spec["command"],
                "args": list(spec.get("args", [])),
            }
            if spec.get("env"):
                entry["env"] = dict(spec["env"])
            return entry, False

        token = read_secret_token(home, rel_token)
        headers = merged_headers(spec, client_name, token)
        entry = {"url": spec["url"]}
        if headers:
            entry["headers"] = headers
        return entry, bool(token)

    if dialect == "opencode":
        if transport == "stdio":
            entry = {
                "type": "local",
                "command": [spec["command"], *list(spec.get("args", []))],
            }
            if spec.get("env"):
                entry["environment"] = dict(spec["env"])
            return entry, False

        token = read_secret_token(home, rel_token)
        headers = merged_headers(spec, client_name, token)
        entry = {
            "type": "remote",
            "url": spec["url"],
        }
        if headers:
            entry["headers"] = headers
        return entry, bool(token)

    if dialect == "grok":
        if transport == "stdio":
            entry = {
                "command": spec["command"],
                "args": list(spec.get("args", [])),
            }
            if spec.get("env"):
                entry["env"] = dict(spec["env"])
            entry["enabled"] = True
            return entry, False

        # Grok natively supports bearer_token_file without embedding secrets.
        headers = merged_headers(spec, client_name, "")
        entry = {
            "url": spec["url"],
            "enabled": True,
        }
        if rel_token:
            entry["bearer_token_file"] = f"~/{rel_token}"
        if headers:
            entry["headers"] = headers
        return entry, False

    if dialect == "zaly":
        if transport == "stdio":
            entry = {
                "type": "stdio",
                "command": spec["command"],
                "args": list(spec.get("args", [])),
            }
            if spec.get("env"):
                entry["env"] = dict(spec["env"])
            return entry, False

        token = read_secret_token(home, rel_token)
        headers = merged_headers(spec, client_name, token)
        entry = {"type": "http", "url": spec["url"]}
        if headers:
            entry["headers"] = headers
        return entry, bool(token)

    fail(f"dialecto de cliente MCP no soportado: {dialect!r}")
    raise AssertionError("unreachable")


def toml_key(key: str) -> str:
    if BARE_TOML_KEY_RE.match(key):
        return key
    return json.dumps(key)


def toml_value(value: Any) -> str:
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, str):
        return json.dumps(value)
    if isinstance(value, list):
        return "[" + ", ".join(toml_value(item) for item in value) + "]"
    if isinstance(value, dict):
        inner = ", ".join(f"{toml_key(k)} = {toml_value(v)}" for k, v in value.items())
        return "{ " + inner + " }"
    fail(f"tipo no serializable a TOML: {type(value).__name__}")
    raise AssertionError("unreachable")


def render_toml_server(prefix: str, server_name: str, entry: dict[str, Any]) -> str:
    lines = [f"[{prefix}.{toml_key(server_name)}]"]
    subtables: list[tuple[str, dict[str, Any]]] = []
    for key, value in entry.items():
        if key == "headers" and isinstance(value, dict):
            subtables.append((key, value))
        else:
            lines.append(f"{toml_key(key)} = {toml_value(value)}")
    for sub_key, sub_dict in subtables:
        lines.append("")
        lines.append(f"[{prefix}.{toml_key(server_name)}.{toml_key(sub_key)}]")
        for k, v in sub_dict.items():
            lines.append(f"{toml_key(k)} = {toml_value(v)}")
    return "\n".join(lines) + "\n"


def parse_toml_header_segments(line: str) -> list[str] | None:
    stripped = line.strip()
    if not stripped.startswith("[") or "]" not in stripped:
        return None
    if stripped.startswith("[["):
        return None
    # Strip trailing comment if outside quotes; parse via tomllib for accuracy.
    try:
        parsed = tomllib.loads(stripped + "\n")
    except tomllib.TOMLDecodeError:
        return None
    segments: list[str] = []
    node: Any = parsed
    while isinstance(node, dict) and len(node) == 1:
        k, v = next(iter(node.items()))
        segments.append(k)
        node = v
    return segments if segments else None


def plan_json_client(
    client_name: str,
    client_cfg: dict[str, Any],
    servers: dict[str, dict[str, Any]],
    home: Path,
) -> dict[str, Any]:
    path = home / client_cfg["path"]
    container_path: list[str] = list(client_cfg["container_path"])
    dialect = client_cfg["dialect"]

    raw = path.read_text(encoding="utf-8") if path.exists() else ""
    if raw.strip():
        try:
            data = json.loads(raw)
        except json.JSONDecodeError as exc:
            fail(f"{path} no es JSON válido ({exc}). No se sobrescribe.")
        if not isinstance(data, dict):
            fail(f"{path} debe contener un objeto JSON raíz. No se sobrescribe.")
    else:
        data = {}

    node: dict[str, Any] = data
    traversed = ""
    for key in container_path:
        traversed = f"{traversed}.{key}"
        if key in node and not isinstance(node[key], dict):
            fail(f"{path} tiene {traversed} no-objeto. No se sobrescribe.")
        node = node.setdefault(key, {})

    expected: dict[str, dict[str, Any]] = {}
    has_secret = False
    for server_name, spec in servers.items():
        entry, embedded_secret = build_client_entry(dialect, client_name, spec, home)
        expected[server_name] = entry
        has_secret = has_secret or embedded_secret

    already_matches = path.exists() and all(
        node.get(name) == entry for name, entry in expected.items()
    )
    desired_mode = 0o600 if has_secret else (path.stat().st_mode & 0o777 if path.exists() else 0o644)
    mode_matches = path.exists() and ((path.stat().st_mode & 0o777) == desired_mode)

    if already_matches and (not has_secret or mode_matches):
        return {
            "client": client_name,
            "path": path,
            "changed": False,
            "mode_only": False,
            "mode": desired_mode,
            "content": None,
            "servers": list(expected.keys()),
        }

    if already_matches and has_secret and not mode_matches:
        return {
            "client": client_name,
            "path": path,
            "changed": True,
            "mode_only": True,
            "mode": desired_mode,
            "content": None,
            "servers": list(expected.keys()),
        }

    for name, entry in expected.items():
        node[name] = entry

    new_content = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
    return {
        "client": client_name,
        "path": path,
        "changed": True,
        "mode_only": False,
        "mode": desired_mode,
        "content": new_content,
        "servers": list(expected.keys()),
    }


def plan_toml_client(
    client_name: str,
    client_cfg: dict[str, Any],
    servers: dict[str, dict[str, Any]],
    home: Path,
) -> dict[str, Any]:
    path = home / client_cfg["path"]
    prefix = client_cfg["table_prefix"]
    dialect = client_cfg["dialect"]

    raw = path.read_text(encoding="utf-8") if path.exists() else ""
    text = raw if raw.strip() else ""
    if text:
        try:
            existing_parsed = tomllib.loads(text)
        except tomllib.TOMLDecodeError as exc:
            fail(f"{path} no es TOML válido ({exc}). No se sobrescribe.")
    else:
        existing_parsed = {}

    expected: dict[str, dict[str, Any]] = {}
    for server_name, spec in servers.items():
        entry, _ = build_client_entry(dialect, client_name, spec, home)
        expected[server_name] = entry

    target_names = set(expected.keys())

    kept: list[str] = []
    skip = False
    for line in text.splitlines(keepends=True):
        stripped = line.strip()
        if stripped.startswith("[["):
            skip = False
            kept.append(line)
            continue
        segs = parse_toml_header_segments(line)
        if segs is not None:
            if len(segs) >= 2 and segs[0] == prefix and segs[1] in target_names:
                skip = True
                continue
            if skip:
                skip = False
        if not skip:
            kept.append(line)

    rendered_blocks = [
        render_toml_server(prefix, server_name, entry)
        for server_name, entry in expected.items()
    ]
    canonical = "\n".join(block.rstrip("\n") for block in rendered_blocks) + "\n"

    body = "".join(kept).rstrip()
    new_content = f"{body}\n\n{canonical}" if body else canonical

    try:
        new_parsed = tomllib.loads(new_content)
    except tomllib.TOMLDecodeError as exc:
        fail(
            f"no se pueden escribir los MCPs ({', '.join(expected)}) en {path} ({exc}). "
            "No se sobrescribe."
        )

    parsed_servers = new_parsed.get(prefix, {})
    if not isinstance(parsed_servers, dict) or any(
        parsed_servers.get(name) != spec for name, spec in expected.items()
    ):
        fail(
            f"los MCPs ({', '.join(expected)}) en {path} no quedaron con el contrato esperado. "
            "No se sobrescribe."
        )

    existing_servers = existing_parsed.get(prefix, {})
    already_semantically_equal = (
        path.exists()
        and isinstance(existing_servers, dict)
        and all(existing_servers.get(name) == spec for name, spec in expected.items())
    )
    current_norm = raw if raw.endswith("\n") or raw == "" else raw + "\n"
    if path.exists() and (current_norm == new_content or already_semantically_equal):
        return {
            "client": client_name,
            "path": path,
            "changed": False,
            "mode_only": False,
            "mode": path.stat().st_mode & 0o777,
            "content": None,
            "servers": list(expected.keys()),
        }

    mode = path.stat().st_mode & 0o777 if path.exists() else 0o644
    return {
        "client": client_name,
        "path": path,
        "changed": True,
        "mode_only": False,
        "mode": mode,
        "content": new_content,
        "servers": list(expected.keys()),
    }


def load_manifest(manifest_path: Path) -> dict[str, Any]:
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        fail(f"no se puede cargar el manifiesto {manifest_path}: {exc}")
    if not isinstance(data, dict) or not isinstance(data.get("clients"), dict) or not isinstance(data.get("servers"), dict):
        fail(f"manifiesto inválido en {manifest_path}: requiere objetos 'clients' y 'servers'.")
    return data


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Sincroniza MCPs desde un manifiesto único.")
    parser.add_argument("--manifest", required=True, type=Path, help="Ruta a mcp-servers.json")
    parser.add_argument("--home", type=Path, help="Directorio HOME destino")
    parser.add_argument("--user", required=True, help="Nombre de usuario efectivo")
    parser.add_argument("--check", action="store_true", help="Solo verificar sin escribir cambios")
    parser.add_argument("--in-group", help="Devuelve 0 si --user pertenece al grupo indicado, 1 si no")
    args = parser.parse_args(argv)

    try:
        manifest = load_manifest(args.manifest)
        groups: dict[str, list[str]] = manifest.get("groups", {})
        if args.in_group is not None:
            if args.in_group not in groups:
                fail(f"grupo desconocido en el manifiesto: {args.in_group!r}")
            return 0 if args.user in groups[args.in_group] else 1

        if args.home is None:
            fail("--home es obligatorio salvo con --in-group")

        clients_cfg: dict[str, dict[str, Any]] = manifest["clients"]
        servers_cfg: dict[str, dict[str, Any]] = manifest["servers"]
        secret_dirs: list[dict[str, Any]] = manifest.get("secret_dirs", [])

        per_client: dict[str, dict[str, dict[str, Any]]] = {}
        missing_token_notices: list[str] = []
        seen_token_files: set[str] = set()

        for server_name, spec in servers_cfg.items():
            if not entry_applies_to_user(spec, args.user, groups):
                continue
            rel_token = spec.get("bearer_token_file")
            if rel_token and rel_token not in seen_token_files:
                seen_token_files.add(rel_token)
                token_path = args.home / rel_token
                if not token_path.is_file() or not token_path.read_text(encoding="utf-8").strip():
                    missing_token_notices.append(
                        f"==> [chezmoi] Falta {token_path}. {server_name} queda declarado y usará el archivo cuando exista."
                    )
            for client_name in spec.get("clients", []):
                if client_name not in clients_cfg:
                    fail(f"servidor {server_name!r} referencia cliente desconocido {client_name!r}")
                per_client.setdefault(client_name, {})[server_name] = spec

        # Phase 1: Plan & validate ALL targeted client files before touching disk.
        plans: list[dict[str, Any]] = []
        for client_name, client_cfg in clients_cfg.items():
            assigned = per_client.get(client_name)
            if not assigned:
                continue
            fmt = client_cfg.get("format")
            if fmt == "json":
                plans.append(plan_json_client(client_name, client_cfg, assigned, args.home))
            elif fmt == "toml":
                plans.append(plan_toml_client(client_name, client_cfg, assigned, args.home))
            else:
                fail(f"formato de cliente no soportado: {fmt!r}")

        for notice in missing_token_notices:
            print(notice)

        if args.check:
            out_of_sync = [p for p in plans if p["changed"]]
            for plan in plans:
                status = "DRIFT" if plan["changed"] else "OK"
                print(
                    f"[{status}] {plan['client']} ({plan['path']}): "
                    f"{', '.join(plan['servers'])}"
                )
            return 1 if out_of_sync else 0

        # Phase 2: Harden secret directories and write changes atomically.
        harden_secret_dirs(args.home, args.user, groups, secret_dirs)
        for plan in plans:
            path: Path = plan["path"]
            srv_list = ", ".join(plan["servers"])
            if not plan["changed"]:
                print(f"==> [chezmoi] MCPs [{srv_list}] ya sincronizados en {plan['client']} ({path}).")
                continue
            if plan["mode_only"]:
                path.chmod(plan["mode"])
                print(f"==> [chezmoi] Permisos ajustados (0{plan['mode']:o}) en {plan['client']} ({path}).")
                continue
            path.parent.mkdir(parents=True, exist_ok=True)
            tmp = path.with_name(path.name + ".tmp")
            tmp.write_text(plan["content"], encoding="utf-8")
            tmp.chmod(plan["mode"])
            tmp.replace(path)
            print(f"==> [chezmoi] MCPs [{srv_list}] configurados en {plan['client']} ({path}).")

        return 0
    except SyncError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
