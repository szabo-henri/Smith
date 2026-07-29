/// The two Ollama models Nemo routes between (mirrors the backend's
/// `llm/models_registry.py` — "fast" and "deep" are the wire values sent
/// over the WebSocket).
enum ModelKey {
  fast('fast', 'Rapide', 'Qwen2.5-Coder 14B', 'qwen2.5-coder:14b'),
  deep('deep', 'Approfondi', 'Qwen3-Coder 30B', 'qwen3-coder:30b');

  const ModelKey(this.wireValue, this.displayName, this.modelLabel, this.modelTag);

  /// Value sent to / received from the backend (`"fast"` or `"deep"`).
  final String wireValue;

  /// Short label for the model selector ("Rapide" / "Approfondi").
  final String displayName;

  /// Full model name, shown for transparency about which model answered.
  final String modelLabel;

  /// The actual Ollama tag this maps to (mirrors `llm/models_registry.py`).
  /// `conversations` rows store this tag, not the wire key, so this is what
  /// lets a *historical* turn loaded from the sidebar show which model
  /// answered it — see [fromModelTag].
  final String modelTag;

  static ModelKey? fromWire(String? value) {
    for (final key in ModelKey.values) {
      if (key.wireValue == value) return key;
    }
    return null;
  }

  static ModelKey? fromModelTag(String? tag) {
    for (final key in ModelKey.values) {
      if (key.modelTag == tag) return key;
    }
    return null;
  }
}
