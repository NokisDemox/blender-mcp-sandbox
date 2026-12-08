"""Merge the Claude Code login fields of a host ``.claude.json`` into the container's.

Run inside the container by ``make sync`` (AI_CONFIG=host). The host file
arrives on stdin; only the account fields below are taken from it, so the
container keeps its own projects, trust decisions and caches.
"""

import json
import logging
import os
import sys
import tempfile
from pathlib import Path
from typing import Any

LOGIN_KEYS = ("oauthAccount", "userID", "hasCompletedOnboarding", "lastOnboardingVersion")

log = logging.getLogger("merge_claude_login")


def read_json(text: str, source: str) -> dict[str, Any]:
    """Parse a JSON object, returning an empty dict for empty input.

    Args:
        text (str): Raw file content.
        source (str): Name used in error messages.

    Returns:
        dict[str, Any]: The parsed object.

    Raises:
        ValueError: If the content is not a JSON object.
    """
    if not text.strip():
        return {}
    data = json.loads(text)
    if not isinstance(data, dict):
        raise ValueError(f"{source} is not a JSON object")
    return data


def merge_login(host: dict[str, Any], container: dict[str, Any]) -> dict[str, Any]:
    """Copy the login fields present in ``host`` over ``container``.

    Args:
        host (dict[str, Any]): Host ``.claude.json`` content.
        container (dict[str, Any]): Container ``.claude.json`` content.

    Returns:
        dict[str, Any]: A new dict with the container content plus the host login fields.
    """
    merged = dict(container)
    merged.update({key: host[key] for key in LOGIN_KEYS if key in host})
    return merged


def write_private(path: Path, data: dict[str, Any]) -> None:
    """Write ``data`` as JSON to ``path`` atomically with mode 0600.

    Args:
        path (Path): Destination file.
        data (dict[str, Any]): Content to write.
    """
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=2)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)
    except OSError:
        Path(tmp).unlink(missing_ok=True)
        raise


def main() -> int:
    """Merge stdin (host file) into the path given as the only argument.

    Returns:
        int: Process exit code.
    """
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    if len(sys.argv) != 2:
        log.error("usage: merge_claude_login.py <container .claude.json> < host .claude.json")
        return 2
    target = Path(sys.argv[1])
    try:
        host = read_json(sys.stdin.read(), "host .claude.json")
        container = read_json(target.read_text(encoding="utf-8"), str(target)) if target.exists() else {}
        write_private(target, merge_login(host, container))
    except (OSError, ValueError) as err:
        log.error("Could not merge the Claude login: %s", err)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
