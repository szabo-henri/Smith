AVAILABLE_MODELS = {
    "fast": {
        "tag": "qwen2.5-coder:14b",
        "display_name": "Qwen2.5-Coder 14B",
        "description": "Rapide, pour les échanges courants",
    },
    "deep": {
        "tag": "qwen3-coder:30b",
        "display_name": "Qwen3-Coder 30B",
        "description": "Plus lent, pour les tâches complexes",
    },
}

DEFAULT_MODEL = "fast"


def get_model_tag(model_key: str) -> str:
    return AVAILABLE_MODELS[model_key]["tag"]
