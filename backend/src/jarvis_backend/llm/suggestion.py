import re

# Keyword/heuristic signals only — no LLM call. Caller is responsible for only
# invoking this when the user is currently on the "fast" model.
_DEEP_DIVE_PATTERNS = [
    r"creus\w*",
    r"approfond\w*",
    r"va\s+(?:encore\s+)?plus\s+loin",
    r"plus\s+(?:précis|rigoureux)",
    r"détail",
    r"prends?\s+ton\s+temps",
    r"profondeur",
    r"exhaustif",
    r"d[ée]veloppe\s+(?:davantage|plus)",
]

_DEEP_DIVE_REGEX = re.compile("|".join(_DEEP_DIVE_PATTERNS), re.IGNORECASE)


def should_suggest_deep_model(message: str) -> bool:
    """True if the message hints the user wants a deeper, more careful answer."""
    return bool(_DEEP_DIVE_REGEX.search(message))
