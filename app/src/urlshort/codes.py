"""Short-code generation and URL validation."""

import re
import secrets
import string
from urllib.parse import urlsplit

ALPHABET = string.digits + string.ascii_letters  # base62
CODE_LENGTH = 7
MAX_URL_LENGTH = 2048

_CODE_RE = re.compile(r"[0-9A-Za-z]{7}")


def generate_code() -> str:
    return "".join(secrets.choice(ALPHABET) for _ in range(CODE_LENGTH))


def is_valid_code(code: str) -> bool:
    return _CODE_RE.fullmatch(code) is not None


def validate_url(url: str) -> str:
    """Return the URL unchanged, or raise ValueError if it must not be shortened."""
    if len(url) > MAX_URL_LENGTH:
        raise ValueError(f"URL must be at most {MAX_URL_LENGTH} characters")
    if any(c.isspace() or not c.isprintable() for c in url):
        raise ValueError("URL must not contain whitespace or control characters")
    parts = urlsplit(url)  # raises ValueError on malformed hosts
    if parts.scheme not in ("http", "https"):
        raise ValueError("URL scheme must be http or https")
    if not parts.hostname:
        raise ValueError("URL must have a host")
    _ = parts.port  # raises ValueError if the port is not a valid number
    return url
