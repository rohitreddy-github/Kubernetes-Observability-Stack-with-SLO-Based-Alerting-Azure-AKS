import pytest
from urlshort.codes import generate_code, is_valid_code, validate_url


def test_generated_codes_are_valid_and_random():
    codes = {generate_code() for _ in range(200)}
    assert len(codes) == 200
    assert all(len(c) == 7 and c.isascii() and c.isalnum() for c in codes)
    assert all(is_valid_code(c) for c in codes)


@pytest.mark.parametrize(
    "code", ["", "abc", "abcdefgh", "abc-123", "abcdef\n", "abcdefg\n", "äbcdefg"]
)
def test_malformed_codes_are_rejected(code):
    assert not is_valid_code(code)


@pytest.mark.parametrize(
    "url",
    [
        "https://example.com",
        "http://example.com:8080/path?q=1#frag",
        "HTTPS://EXAMPLE.COM",
        "https://example.com/" + "a" * (2048 - len("https://example.com/")),
    ],
)
def test_valid_urls_are_accepted(url):
    assert validate_url(url) == url


@pytest.mark.parametrize(
    "url",
    [
        "",
        "example.com",
        "ftp://example.com",
        "javascript:alert(1)",
        "https://",
        "https:///path",
        "https://:443/path",
        "https://example.com:notaport",
        "https://[bad",
        "https://example.com/a b",
        "https://example.com/\x00",
        "https://example.com/\ud800",
        "https://example.com/" + "a" * (2049 - len("https://example.com/")),
    ],
)
def test_invalid_urls_are_rejected(url):
    with pytest.raises(ValueError):
        validate_url(url)
